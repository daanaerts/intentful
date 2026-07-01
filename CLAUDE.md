# CLAUDE.md — working anchor for intentful

Native macOS (later iOS) SwiftUI app: name an intent → **shape** which apps/sites
belong to it → access resolves to **three deterministic zones** (ADR-0017): your
always-open + the session's apps **open**; anything else off-lane gets **one breath**
(an 8s pause, then it opens); the apps/sites on your **block list** are a hard wall for
the session. Not a dial — you curate two lists, the behavior is fixed. ADHD-first ·
100% on-device · consistency-not-streaks.

## Canonical docs (read these, not a private memory)
- **`PLAN.md`** — living status board (✅ done / 🔜 next / 🔒 VM-tier / 🍎 entitlement).
- **`ENFORCEMENT.md`** — the dangerous-tier build plan (friction **and** block, by enforcement strength).
- **`DECISIONS.md`** — architecture decisions + their *why* (append new ones here).
- **`SCIENCE.md`** + `science/` — cited authority for all coaching copy; read before writing any nudge.
- **`README.md`** — build/run.

## Persisting knowledge — prefer in-repo docs
Durable decisions, conventions, and rationale go in the **in-repo docs above**
(non-opaque, version-controlled), **not** in an agent's private memory. Memory is
kept minimal: a pointer to these docs + genuinely personal facts. When you make
or change an architectural decision, record it in `DECISIONS.md`.

## Hard rules (don't violate without recording the change in DECISIONS.md)
- **Zero third-party runtime dependencies** — Apple first-party only; justify any addition. (ADR-0001)
- **The spine is the pure `SessionEngine.decide(Target) -> .open | .wait(s) | .block`.** The LLM only *understands*; rules + catalog + picks *build the lane*; actuators only *render* the decision. Keep `IntentfulCore` pure (no UI / system APIs).
- **Match targets via `TargetMatcher`, never `==`.** Persistence is tolerant-decode + loss-resistant (additive fields default; bump version + migrate otherwise).
- **Voice is LOCKED:** warm + lowercase; CTA "start intentful session", status "focusing on"; never punitive words; growth, not streaks; the escape is the 🎟️ "get out of jail free" card. "holding the space" is retired. **Warm ≠ coddling: no parental "i've got you" / "want me to handle it for you" caretaker signaling.** Treat the user as a capable adult whose agency we facilitate — intentful is a tool they wield, not a nanny protecting a fragile person. (No-shame framing for lapses is fine and different — that removes judgment, it doesn't coddle.) (ADR-0006)
- **Show, don't tell.** The UI demonstrates its value; it never narrates or takes credit for it. No self-congratulation ("intentful shaped this for you"), no restating what's already on screen, no explaining the mechanism as it happens. Spend words on the human reframe, not the plumbing. Status labels ("focusing on") are allowed; narration isn't. **Plain language — never internal jargon in user copy (e.g. the word "lane" is an architecture term, never shown to users; say "session" / "apps & sites").** (ADR-0011)
- **Never the word "pause" in user copy — it's ambiguous.** Split it: **"step away"** = a brief real-life interruption (holds the timer, you stay in-session, off-lane stays closed, no shame); **"get out of jail free" 🎟️** = a *chosen*, contained off-lane break. Distinct words, distinct glyphs (⏸ = step away, 🎟️ = break), distinct behavior. (ADR-0012)
- **Access is TWO curated lists → THREE deterministic zones, not a dial (ADR-0017).** The user curates exactly **two lists**: **always allowed** (`safelist`) and the **block list** (`kryptonite`). `decide()` resolves by membership only: **open** (allowed ∪ session lane) · **wall** (block list → `.block` for the whole session) · **one-breath** (*everything else* off-lane → an 8s pause `frictionDelay`, then it opens). The grey one-breath zone is **behavior, not a setting** — never surface it as a list or an explainer in settings (ADR-0011 show-don't-tell; it's just the consequence of the two lists). Friction is fixed; never expose an intensity dial. The wall stays a wall during a 🎟️ break / step-away (only the grey zone relaxes); escape is ending the session or ⌃⌥⌘-Esc. There is **no `suspend` standing tier** — cue-clearing is the per-session clear-space screen (`ClearOnStart`). **Voice (the split that matters):** the *list/noun* is plain — **"block list" / "add to block list" / "block this"** (matches how a user thinks; "blacklist" stays banned as jargon). The *in-the-moment wall copy stays warm + self-authored* — **"you asked to keep this shut,"** never a punitive red "BLOCKED." Never recovery/addict framing ("done with these"/"quit"/"swore off") — that centers the craving. Gray copy: the **escape is the hero** ("← back to {intent}"), "open anyway" breathes-while-disabled for the 8s, the reflective "is this part of {intent}?" is a quiet subtitle (the *one sec* dismantling: the escape + delay do the work, not the message). (ADR-0017)
- **Apps are ALWAYS shown with their real app icon, never text-only** (sites: the globe). Compose `AppIcon(target:)`. (ADR-0005)
- **Design tokens live in `Theme.swift`** — compose from it; never raw hex/opacity/radius/font literals.
- **Visual language is being replaced: "warm calm" green/glow → "paper + command field" (matter-of-fact, editorial, anti-AI-slop).** Spec + token-migration map in **DECISIONS.md ADR-0013**; the **visual source of truth is `mockups/theme-a-*.html`** (screens · typing · island). Until `Theme.swift` is ported, the green/`warm`/glass tokens there are *legacy* — build new UI from ADR-0013 + the mockups, not the old tokens. (ADR-0013)
- **Dangerous-tier enforcement is VM-or-guarded, never raw on the host.** The **shield + `CGEvent`** tier stays **Tart-VM-only** (it can cover the screen / swallow input) with the ⌃⌥⌘-Esc panic + watchdog — never run an un-watchdogged shield on the host. The **NetworkExtension content filter** may be developed on the host **only behind the default-`.allow()` dev-guard** (over-block radius bounded to the armed domains; recover a stuck sysext with `systemextensionsctl uninstall <team> <bundle>`). **VM work is PAUSED (2026-06-28) until one of us flags we need it again** (tier-D shield, or hardening the sysext install/uninstall lifecycle). See DECISIONS ADR-0003.

## Dev loop
`swift test` (core) · `swift run intentful-snapshot <dir>` then Read the PNGs (UI headlessly) · `swift run intentful-llm` (parser) · `swift run intentful` (engine CLI). Toolchain: Swift 6.2 / Xcode 26 / Apple Silicon / macOS 26.

**Running the GUI — use the bundle, not the raw exec.** The raw `swift run IntentfulApp` exec has a **nil bundle id**, which breaks the activation watcher's "don't hide myself" self-filter (`Enforcement.swift`) — so enforcement misbehaves. Always test via the real bundle:
`pkill -f "MacOS/IntentfulDev"; ./bundle-app.sh && open IntentfulDev.app`
(the SwiftPM dev build is now **IntentfulDev.app** / `eu.intentful.app.dev` — deliberately named apart from the signed Xcode **Intentful.app** / `eu.intentful.app` so the two are unmistakable in Finder · Dock · ⌘-Tab · menu bar.)
Run **exactly one** instance: a stray `swift run` exec ("black icon · exec" in the Dock) **plus** the bundle (real logo) = two menu-bar items and you'll test the wrong/stale one. `open` launches detached (no background-task babysitting; the bundle's exec is named `Intentful`, the raw one `IntentfulApp`).

## Gating AI sessions (MCP-GATE — dogfood)
intentful ships a local MCP relay (`intentful-mcp`) that gates *AI sessions*, not just apps/sites: build plan in **`MCP-GATE.md`**. **If the `intentful` MCP server is connected** (run `./mcp/register-mcp.sh` once, approve it in `claude`): when you start a new task — or the work clearly changes direction mid-session — call **`check_alignment`** with a one-line summary *before going deep*; if a good idea surfaces that isn't part of the current focus, call **`park_vector`** to keep it for later instead of chasing it now. Best-effort nudges, not gates — proceed normally when the server isn't connected. The judge runs on-device in the app; in Tier 0 only a terse verdict ever crosses to Claude (the intent text never does).
