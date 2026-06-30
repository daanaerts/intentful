#!/usr/bin/env python3
"""
replay.py — replay Daan's REAL exported sessions through the spike's metrics.

This is the consumer end of Rung 4 (the private replay log). The app dumps its
on-device session log with:

    intentful export-log > log.json          # (or the 🛠 debug "export" button)

and this reads that JSON and answers the questions the simulator could only model
— now on real behaviour:

  • corrections-to-convergence / S2-zero / cumulative corrections  (is it actually
    hitting zero by sighting 2–3, on YOUR intents?)
  • FALSIFIER 1 — does the cold-start usage prior rank your CONFIRMED tool first?
    (the `coldStartUsage` rows: how often did predicted == confirmed at first sight?)
  • FALSIFIER 2 — how often do you NAME the tool in the utterance? (if ≥~75%, a
    regex substring extractor would win — still no LLM. FINDINGS "Named falsifiers".)

It reuses the EXACT spine helpers from the spike (normalize_key, convergence) so the
numbers are comparable to harness.py. Pure stdlib; nothing leaves the machine.

    python3 eval/personalization/replay.py log.json
"""

from __future__ import annotations

import json
import os
import re
import statistics
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import methods as M          # normalize_key / summarize — the real LearnedLookup spine
import harness as H          # convergence_for_intent / sym_diff


SCHEMA = "intentful.sessionlog.v1"


# ----------------------------------------------------------------------------
# Target set handling — match the Swift TargetMatcher's spirit on the common
# denominator both sides always carry: apps by display name, sites by host. The
# predicted lane may hold name-only apps (from the rules base) while the confirmed
# lane carries bundle ids, so keying on bundleID would invent false corrections;
# the name is consistent across both. (TargetMatcher uses bundleID-or-name; here
# name is the safe shared key.)
# ----------------------------------------------------------------------------

def _norm_host(h: str) -> str:
    h = (h or "").strip().lower()
    if "://" in h:
        h = h.split("://", 1)[1]
    h = h.split("/", 1)[0].split(":", 1)[0]
    return h[4:] if h.startswith("www.") else h


def target_key(t: dict):
    typ = t.get("type", "app")
    if typ == "site":
        return ("site", _norm_host(t.get("name", "")))
    return ("app", (t.get("name") or "").strip().lower())


def target_set(targets) -> set:
    return {target_key(t) for t in (targets or []) if (t.get("name") or "").strip()}


def app_names(targets) -> list:
    return [(t.get("name") or "").strip() for t in (targets or [])
            if t.get("type", "app") == "app" and (t.get("name") or "").strip()]


# ----------------------------------------------------------------------------
# Falsifier 2 — tool-naming rate. Did the user name a confirmed app in the words?
# An app counts as "named" if a significant token of its name (len>=3, e.g.
# "figma", "code", "xcode") appears in the normalized utterance.
# ----------------------------------------------------------------------------

def names_a_tool(utterance: str, confirmed) -> bool:
    low = utterance.lower()
    for name in app_names(confirmed):
        for tok in name.lower().replace("-", " ").split():
            # whole-word match, not bare substring — else "mail" hits "email",
            # "arc" hits "research", and the named-the-tool rate inflates.
            if len(tok) >= 3 and re.search(r"\b" + re.escape(tok) + r"\b", low):
                return True
    return False


# ----------------------------------------------------------------------------

def load(path: str) -> list:
    with open(path) as f:
        blob = json.load(f)
    if blob.get("schema") != SCHEMA:
        print(f"⚠️  unexpected schema {blob.get('schema')!r} (want {SCHEMA!r}) — trying anyway")
    return blob.get("entries", [])


def replay(entries: list):
    if not entries:
        print("the session log is empty — dogfood a few sessions, then export again.")
        return

    # Per-session corrections + grouping by the spine's normalized intent key.
    by_intent = defaultdict(list)        # key -> list of (order_index, corr)
    cum = 0
    cold_corrs = []                      # corrections on coldStartUsage rows (falsifier 1)
    cold_zero = 0
    cold_total = 0
    named = 0
    by_source = defaultdict(lambda: {"n": 0, "corr": 0})

    for i, e in enumerate(entries):
        pred = target_set(e.get("predicted"))
        conf = target_set(e.get("confirmed"))
        corr = H.sym_diff(pred, conf)
        cum += corr

        src = e.get("source", "kindBase")
        by_source[src]["n"] += 1
        by_source[src]["corr"] += corr

        if src == "coldStartUsage":
            cold_total += 1
            cold_corrs.append(corr)
            if corr == 0:
                cold_zero += 1

        if names_a_tool(e.get("rawUtterance", ""), e.get("confirmed")):
            named += 1

        # Group repeats by the SAME key the app learns on: its duration-stripped
        # summary (so "x for 45m" and "x" are one intent). Fall back to the raw text
        # for logs written before `summary` was recorded.
        key = M.normalize_key(e.get("summary") or e.get("rawUtterance", ""))
        by_intent[key].append((i, corr))

    # Convergence over recurring intents (seen >=2x), keyed like the harness.
    ctc, s2_hits, s2_total = [], 0, 0
    for key, seq in by_intent.items():
        if len(seq) < 2:
            continue
        seq = [(n, c) for n, (_, c) in enumerate(seq, start=1)]   # sighting index 1..N
        s2_total += 1
        for sight, c in seq:
            if sight == 2:
                if c == 0:
                    s2_hits += 1
                break
        conv = H.convergence_for_intent(seq)
        ctc.append(conv if conv is not None else 99)

    n = len(entries)
    print(f"\n# replay — {n} logged sessions, {len(by_intent)} distinct intents\n")
    print(f"cumulative corrections        {cum}   ({cum / n:.2f} per session)")
    if ctc:
        print(f"S2-zero (2nd sighting clean)  {s2_hits}/{s2_total} = {s2_hits / s2_total:.2f}"
              f"   (higher better)")
        print(f"CtC median (sighting→0 edits) {statistics.median(ctc):.0f}"
              f"   ({sum(1 for c in ctc if c <= 3)}/{len(ctc)} converged ≤3)")
    else:
        print("S2-zero / CtC                 — (no intent seen twice yet)")

    print("\n— falsifier 1: does the cold-start usage prior rank your confirmed tool first? —")
    if cold_total:
        print(f"coldStartUsage rows           {cold_total}")
        print(f"  predicted == confirmed      {cold_zero}/{cold_total} = {cold_zero / cold_total:.2f}"
              f"   (zero-edit cold starts)")
        print(f"  mean corrections cold       {statistics.mean(cold_corrs):.2f}")
    else:
        print("  no coldStartUsage rows yet (every start matched a learned mapping, or the")
        print("  prior had no candidates) — keep dogfooding fresh intents.")

    print("\n— falsifier 2: how often do you name the tool in the words? —")
    print(f"named a confirmed app         {named}/{n} = {named / n:.2f}"
          f"   (≥~0.75 ⇒ a substring extractor would win — still no LLM)")

    print("\n— by source (which layer placed the lane) —")
    for src in ["perIntentExact", "perIntentFuzzy", "perKindLearned", "coldStartUsage", "kindBase"]:
        if src in by_source:
            s = by_source[src]
            print(f"  {src:<16} {s['n']:>4}   {s['corr'] / s['n']:.2f} corr/session")
    print()


def main():
    if len(sys.argv) < 2:
        print("usage: python3 replay.py <log.json>   "
              "(produce it with: intentful export-log > log.json)")
        sys.exit(1)
    replay(load(sys.argv[1]))


if __name__ == "__main__":
    main()
