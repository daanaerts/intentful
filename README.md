# intentful

A native macOS (later iOS) app that holds a calm gate in front of your computer:
when you sit down you name your intent in a sentence, and intentful **holds the
space** — the tools you need open freely, everything else waits a beat. Focus
without the prison vibe. Primary user: ADHD / executive-function support.

**Status: early prototype.**
- `mockups/` — clickable HTML design prototype (the "feel"; browse them all via `mockups/gallery.html`).
- `Sources/IntentfulCore` — the headless brain (pure logic, fully tested).
- `Sources/intentful-cli` — a CLI driver so the brain runs + is inspectable today.
- The SwiftUI app, on-device LLM, and screen-gate come next.

## The brain (`IntentfulCore`)
Pure, deterministic, no UI or system APIs — so ~90% of iteration is fast `swift test`
with zero risk to your machine.
- **`IntentParser`** — free text → intent + plan. Rules today; Apple Foundation
  Models (on-device LLM) slots in behind the same protocol later.
- **`SessionEngine`** — the state machine: focusing → timebox expired → taper
  (5 → 2 → 1 → gentle lock); the 30s friction decision; managed breaks.
- **`Consistency`** — consistency-over-perfection stats (reclaimed time, focused
  days, best week). Deliberately **no losable streak**.
- **`StateStore`** — persists everything as readable, sorted JSON.

## Build / test / run
```sh
swift test
swift run intentful demo            # scripted end-to-end, hand-advanced clock
swift run intentful start "write the Q3 memo for 45m"
swift run intentful decide site youtube.com
swift run intentful state
swift run intentful done
```
State file: `~/Library/Application Support/intentful/state.json`
(override with `INTENTFUL_STATE=/path/to.json`).

## Run the GUI app
The SwiftUI app must run from a real `.app` bundle, **not** `swift run` — its
enforcement logic depends on `Bundle.main.bundleIdentifier` (the activation
watcher's "don't gate my own window" filter and auto-close's "don't hide myself"
guard both go nil without a bundle). `bundle-app.sh` packages the binary with an
`Info.plist` (`com.intentful.app`) and ad-hoc signs it so TCC prompts stick
across rebuilds.
```sh
./bundle-app.sh            # debug build → Intentful.app  (use `release` for a faster build)
open Intentful.app         # or: open -n Intentful.app   for a fresh instance
```
The menu-bar **🎯 intentful** item carries the **friction enforcement** toggle
(default off — a gentle pause, never a wall). Panic kill-switch: **⌃⌥⌘-Esc**.

## Dev harness (so an agent can inspect + test it)
- Logic lives in the headless package → `swift test`, deterministic via an injectable `Clock`.
- State is human-readable JSON you can `cat` / diff.
- Next: a debug-only localhost control API + snapshot tests of each screen.

## Safety (this app can take over the screen)
Non-dangerous parts (everything so far) run as a normal program. Anything that
captures the screen, taps events, or launches at login gets built in a
**disposable macOS VM**, always with a hardcoded panic keystroke + watchdog
auto-dismiss, and **never** auto-launches at login during dev. The gate ships
first as a normal, killable window; it's promoted to a real shield last.
