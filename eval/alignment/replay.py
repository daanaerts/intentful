#!/usr/bin/env python3
"""
replay.py — replay the REAL exported alignment log to tune the judge on YOUR data.

The consumer end of MCP-GATE Phase 3's private alignment log. The app dumps its
on-device log (nothing leaves the machine) with:

    intentful export-alignment > a.json

and this answers the questions the thresholds were only guessed at (the ADR-0010 τ
work, now on real behaviour):

  • CALIBRATION — when the judge said `divergent` and raised the fork, how often did you
    actually keep it (`later`) vs. just proceed (`now`)? A high `now` rate = the judge
    OVER-fires (false divergent), taxing intentional spawns — the costly error
    (brain_fry design-impl 1). That argues for a LOWER τ_drift / a stricter model gate.
  • SEPARATION — do the cosine similarities of your `later` (true-divergent) calls sit
    BELOW your `now` (false-divergent) calls? If so there's a τ that separates them; we
    print the best split. If they overlap, topic alone can't tell reactive from
    intentional — exactly the proxy limitation the plan flags.
  • STAGE MIX — how much work the cheap embedding stage settles vs. how often the model
    is paid for (the borderline band). If the model fires a lot, widen the band's edges.

Pure stdlib; nothing is sent.

    python3 eval/alignment/replay.py a.json
"""

from __future__ import annotations

import json
import sys
from collections import Counter


def load(path: str) -> list[dict]:
    with open(path) as f:
        data = json.load(f)
    if not isinstance(data, list):
        sys.exit("expected a JSON array (intentful export-alignment)")
    return data


def pct(n: int, d: int) -> str:
    return f"{(100.0 * n / d):.0f}%" if d else "—"


def best_split(later: list[float], now: list[float]) -> tuple[float, float] | None:
    """The cosine cut that best separates kept (later, want LOW) from proceeded (now,
    want HIGH). Returns (threshold, accuracy) or None if either side has no similarities."""
    if not later or not now:
        return None
    cuts = sorted(set(later + now))
    best_t, best_acc = cuts[0], 0.0
    total = len(later) + len(now)
    for t in cuts:
        # predict divergent (correct for `later`) when sim <= t
        correct = sum(1 for s in later if s <= t) + sum(1 for s in now if s > t)
        acc = correct / total
        if acc > best_acc:
            best_acc, best_t = acc, t
    return best_t, best_acc


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit("usage: python3 eval/alignment/replay.py <alignment-log.json>")
    rows = load(sys.argv[1])
    if not rows:
        print("empty log — judge something first (start a session, let Claude call check_alignment).")
        return

    n = len(rows)
    by_source = Counter(r.get("source", "?") for r in rows)
    by_verdict = Counter(r.get("verdict", "?") for r in rows)
    forks = [r for r in rows if r.get("verdict") == "divergent"]
    labelled = [r for r in forks if r.get("choice") in ("now", "later")]
    kept = [r for r in labelled if r.get("choice") == "later"]
    proceeded = [r for r in labelled if r.get("choice") == "now"]

    print(f"\n{n} judged checks · {len(forks)} forks raised · {len(labelled)} with a now/later label\n")

    print("stage mix (where the verdict was settled):")
    for src, c in by_source.most_common():
        print(f"  {src:<14} {c:>4}  {pct(c, n)}")
    print(f"  model-escalation rate: {pct(by_source.get('model', 0), n)}\n")

    print("verdicts:")
    for v, c in by_verdict.most_common():
        print(f"  {v:<14} {c:>4}  {pct(c, n)}")

    if labelled:
        print(f"\ncalibration on the {len(labelled)} forks you answered:")
        print(f"  kept (later) — a TRUE divergent:   {len(kept):>3}  {pct(len(kept), len(labelled))}")
        print(f"  proceeded (now) — a FALSE divergent:{len(proceeded):>3}  {pct(len(proceeded), len(labelled))}")
        if proceeded and len(proceeded) / len(labelled) > 0.5:
            print("  ⚠ over-firing: most forks were proceeded — the judge is taxing intentional"
                  " spawns. Lower τ_drift or raise the model's divergent-clarity floor.")

        later_sims = [r["similarity"] for r in kept if r.get("similarity") is not None]
        now_sims = [r["similarity"] for r in proceeded if r.get("similarity") is not None]
        if later_sims and now_sims:
            lo = sum(later_sims) / len(later_sims)
            hi = sum(now_sims) / len(now_sims)
            print(f"\nseparation (mean cosine):  kept={lo:.3f}   proceeded={hi:.3f}")
            split = best_split(later_sims, now_sims)
            if split:
                t, acc = split
                verdict = "clean" if acc >= 0.8 else ("weak" if acc >= 0.65 else "poor")
                print(f"  best τ split ≈ {t:.3f}  ({acc*100:.0f}% separable — {verdict})")
                if acc < 0.65:
                    print("  → topic alone barely separates your reactive vs intentional spawns;"
                          " this is the proxy limit (MCP-GATE R3). Consider a wait-gap signal.")
    else:
        print("\nno labelled forks yet — proceed/keep a few mid-session forks, then re-export.")
    print()


if __name__ == "__main__":
    main()
