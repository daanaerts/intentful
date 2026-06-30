import Foundation
import IntentfulCore

// A tiny driver so the headless brain is runnable + inspectable today,
// before any window exists. Persists to JSON between invocations.

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    if let data = try? encoder.encode(value), let string = String(data: data, encoding: .utf8) {
        print(string)
    }
}

func describe(_ decision: AccessDecision) -> String {
    switch decision {
    case .open: return "open immediately"
    case .wait(let seconds): return "waits \(Int(seconds))s (not part of this intent)"
    case .block: return "blocked — not this session"
    }
}

/// A scripted end-to-end run with a hand-advanced clock — see the whole arc
/// (intent -> friction -> timebox -> taper -> gentle lock) without waiting.
func runDemo() {
    let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
    let engine = SessionEngine(persisted: .initial, clock: clock, parser: RuleBasedIntentParser())

    print("— starting session —")
    let s = engine.setIntent("write the Q3 memo for 45m")
    print("intent:  \(s.intent!.summary)  ·  kind: \(s.intent!.kind.rawValue)  ·  \(Int((s.intent!.plannedDuration ?? 0) / 60))m")
    print("open:    \(s.plan!.openFreely.map(\.name).joined(separator: ", "))")
    print("waits:   \(s.plan!.waits.map(\.name).joined(separator: ", "))")
    print("github.com  → \(describe(engine.decide(Target(type: .site, name: "github.com"))))")
    print("youtube.com → \(describe(engine.decide(Target(type: .site, name: "youtube.com"))))")

    print("\n— 45 minutes pass —")
    clock.advance(minutes: 45); engine.refresh()
    print("phase: \(engine.session.phase.rawValue)  (time's up)")

    print("\n— the taper (5 → 2 → 1 → lock) —")
    for label in ["+5", "+2", "+1", "next"] {
        let ok = engine.extend()
        print("\(label): \(ok ? "extended, back to focusing" : "taper exhausted — locking gently 🌙")")
        if ok, let d = engine.session.deadline { clock.advance(by: d.timeIntervalSince(clock.now)); engine.refresh() }
    }

    print("\n— consistency (no losable streak) —")
    printJSON(engine.consistency())
}

// MARK: - Command dispatch

let storeURL: URL = {
    if let path = ProcessInfo.processInfo.environment["INTENTFUL_STATE"] {
        return URL(fileURLWithPath: path)
    }
    return StateStore.defaultURL()
}()
let store = StateStore(url: storeURL)

func loadEngine() -> SessionEngine { SessionEngine(persisted: store.load()) }
func save(_ engine: SessionEngine) { try? store.save(engine.snapshot()) }

let arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.first ?? "help"
let rest = arguments.dropFirst().joined(separator: " ")

switch command {
case "plan":
    let parser = RuleBasedIntentParser()
    let intent = parser.parse(rest)
    print("intent:"); printJSON(intent)
    print("base plan:"); printJSON(parser.basePlan(for: intent))

case "start":
    let engine = loadEngine()
    let s = engine.setIntent(rest)
    save(engine)
    print("✦ focusing on: \(s.intent?.summary ?? rest)")
    printJSON(s)

case "state":
    let engine = loadEngine(); engine.refresh(); save(engine)
    printJSON(engine.session)
    print("consistency:"); printJSON(engine.consistency())

case "decide":
    let engine = loadEngine(); engine.refresh()
    let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
    let type: TargetType = (parts.first == "app") ? .app : .site
    let name = parts.count > 1 ? parts[1] : rest
    print("\(name) → \(describe(engine.decide(Target(type: type, name: name))))")

case "extend":
    let engine = loadEngine(); engine.refresh()
    let ok = engine.extend(); save(engine)
    print(ok ? "+ extended" : "locking gently — that's a wrap 🌙")
    printJSON(engine.session)

case "done":
    let engine = loadEngine()
    if let done = engine.finish() {
        save(engine)
        print("🌱 YOU DID IT — \(done.focusedMinutes) focused min on “\(done.intentSummary)”, \(done.detours) detours")
        print("consistency:"); printJSON(engine.consistency())
    } else {
        print("no active session")
    }

case "export-log":
    // Dump the private replay log (Rung 4) as JSON to stdout — pipe it straight into
    // the harness: `intentful export-log > log.json` then
    // `python3 eval/personalization/replay.py log.json`. Read-only; nothing is sent.
    let state = store.load()
    let export = SessionLogExport(exportedAt: Date(), entries: state.sessionLog)
    if let data = try? export.json(), let s = String(data: data, encoding: .utf8) {
        print(s)
    } else {
        FileHandle.standardError.write(Data("could not encode the session log\n".utf8))
    }

case "export-kept":
    // Dump the kept-ideas store (MCP-GATE Phase 2) as JSON to stdout. Read-only;
    // on-device, nothing is sent. Inspect what you parked: `intentful export-kept`.
    printJSON(store.load().keptIdeas)

case "break":
    let engine = loadEngine(); engine.takeBreak(); save(engine)
    print("taking 15. that's okay.")

case "reset":
    try? store.save(.initial)
    print("reset.")

case "demo":
    runDemo()

default:
    print("""
    intentful — focus brain (cli)

    usage:
      intentful start "<intent>"      begin a session, e.g. "write the Q3 memo for 45m"
      intentful plan  "<intent>"      show parsed intent + base plan (no save)
      intentful decide site x.com     would this open now, or wait?
      intentful state                 show current session + consistency
      intentful extend                take a taper extension when time's up
      intentful done                  finish + celebrate
      intentful break                 take a managed 15
      intentful export-log            dump the private replay log as JSON (Rung 4)
      intentful export-kept           dump the kept-ideas store as JSON (MCP-GATE)
      intentful demo                  run a scripted end-to-end scenario
      intentful reset                 clear state

    state file: \(storeURL.path)
    """)
}
