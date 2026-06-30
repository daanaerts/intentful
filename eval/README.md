# eval — a spike bench for the on-device model

**This is a scratchpad, not a spec. Nothing here is decided.** We're poking at
Apple's Foundation Models to see what it can actually do with intentful's
utterances. When something here turns out to be true *and* worth keeping, it
graduates to `DECISIONS.md` / `AI-SHAPING.md` — until then it's all provisional.

## The loop
The model only runs on Daan's machine (macOS 26 / Apple Silicon). So the fast
loop between us is:
1. Claude edits a prompt, the schema, or `probes.json`.
2. Daan runs one command.
3. Daan pastes the output back.
4. We both read it, change one thing, rerun.

Everything is built to make that loop tight and the output easy to paste.

## Run it
```
swift run intentful-eval "work on intentful for 45 minutes"     # one prompt, full output + latency
swift run intentful-eval "..." --context "projects: intentful = a macOS app"   # inject memory
swift run intentful-eval --probes eval/probes.json --reps 3     # whole batch, N times each
```
- **Instructions** live in `eval/prompt.txt` — edit it, rerun, no recompile.
- **Probes** live in `eval/probes.json` — add/edit prompts freely, no recompile.
- **The schema** (kind/minutes/categories/verb/exclusions/confidence) lives in
  `Sources/intentful-eval/Eval.swift` as a SPIKE copy. Changing it recompiles one
  small target (seconds). It is **not** wired into the app.

## The one guardrail (so we don't fool ourselves)
The model's job is *understanding* (kind, minutes, category, verb…). It is **not**
the model's job to pick the actual app/site — that's rules + catalog + memory,
because the model hallucinates bundle IDs. So when a probe note says "→ Weather.app",
that's a *resolver* expectation, never something we judge the model on.

## Sibling spike: `personalization/` — is the LLM even the right tool?
This bench tests the model's *understanding*. The **`personalization/`** folder
asks the prior question: should a model pick the apps **at all**? It reframes
app-selection as cold-start personalization (not NLP) and races behavioral
learning vs FM-prior vs embedding-retrieval on *corrections-to-convergence*.
Result (audit-reviewed): **no generative LLM belongs in the app-pick** — watching
beats prompting on repeats and a free `kMDItemUseCount` read ties the best prompt
at cold start; a small on-device *encoder* is an optional ~11% repeat booster. See
`personalization/FINDINGS.md`. Run `python3 personalization/harness.py`.

## Open spike questions (we're answering these by running, not arguing)
- Can the 6-field schema even come back inside the latency budget (~<500ms warm)?
- Does `verb` tell us anything `kind` doesn't?
- Is the model's self-`confidence` calibrated, or noise?
- Does injecting context ("intentful = my macOS app") actually change the read?
- "check the weather" — a glance, not a session. Does any kind fit? Should it?
