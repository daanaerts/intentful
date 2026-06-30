import Foundation
import FoundationModels

// SPIKE BENCH — isolated from the app spine. Keeps its OWN copy of the schema so we
// can mangle it freely. Does NOT touch HybridIntentParser. Nothing here is a
// committed contract. See eval/README.md.
//
// PIVOT (2026-06-30): dropped the opaque AppCategory enum. The model now picks from
// the user's REAL installed apps (a per-machine menu fed in the prompt). This is
// still closed-set selection — the safe pattern — but the set is concrete apps,
// not 11 lossy buckets. "asana inbox" should pick Asana, not cats=[mail].

// MARK: - The schema we're spiking (mangle freely)

@available(macOS 26, *)
@Generable
enum SpikeKind { case deepWork, communication, learning, admin, freePlay }

@available(macOS 26, *)
@Generable
enum SpikeVerb { case check, write, communicate, consume, research, organize, build, relax }

@available(macOS 26, *)
@Generable
enum SpikeConfidence { case high, medium, low }

@available(macOS 26, *)
@Generable
struct SpikeUnderstanding {
    @Guide(description: "the kind of focus session") var kind: SpikeKind
    @Guide(description: "planned length in minutes; 0 if none is stated") var minutes: Int
    @Guide(description: "the single primary activity verb") var verb: SpikeVerb
    @Guide(description: "exact names, copied from the provided app list, of the apps this person would use for this — most important first; empty if none fit") var apps: [String]
    @Guide(description: "how confident you are in this reading") var confidence: SpikeConfidence
}

// MARK: - probes.json shape (loose on purpose — we're looking, not grading yet)

struct Probe: Codable {
    var id: String
    var utterance: String
    var context: String?
    var pair: String?
    var tags: [String]?
    var note: String?
}

// MARK: - Runner

@main
struct Eval {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())

        guard #available(macOS 26, *) else {
            print("⚠️  Foundation Models needs macOS 26 / Apple Silicon — not available here.")
            return
        }
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason): print("⚠️  on-device model unavailable: \(reason)"); return
        @unknown default: print("⚠️  on-device model unavailable (unknown state)."); return
        }

        var reps = 3
        var instructionsPath: String?
        var corpusPath: String?
        var context: String?
        var positional: [String] = []
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--reps": i += 1; reps = Int(args[safe: i] ?? "") ?? reps
            case "--instructions": i += 1; instructionsPath = args[safe: i]
            case "--probes", "--corpus": i += 1; corpusPath = args[safe: i]
            case "--context": i += 1; context = args[safe: i]
            default: positional.append(args[i])
            }
            i += 1
        }

        let instructions = loadInstructions(instructionsPath)
        let menu = loadMenu()
        print("◆ menu: \(menu.count) apps  ◆ instructions: \(instructions.split(separator: "\n").count) lines\n")

        if let corpusPath {
            await runBatch(path: corpusPath, reps: reps, instructions: instructions, menu: menu)
        } else if !positional.isEmpty {
            await runSingle(positional.joined(separator: " "), context: context, instructions: instructions, menu: menu)
        } else {
            printUsage()
        }
    }

    @available(macOS 26, *)
    static func runSingle(_ text: String, context: String?, instructions: String, menu: [String]) async {
        print("▶ \"\(text)\"" + (context.map { "   [context: \($0)]" } ?? ""))
        let (cold, t1) = await understand(text, context: context, instructions: instructions, menu: menu)
        let (warm, t2) = await understand(text, context: context, instructions: instructions, menu: menu)
        if let cold { print("  cold \(ms(t1)):  \(fmt(cold, menu: menu))") }
        if let warm { print("  warm \(ms(t2)):  \(fmt(warm, menu: menu))") }
    }

    @available(macOS 26, *)
    static func runBatch(path: String, reps: Int, instructions: String, menu: [String]) async {
        guard let data = FileManager.default.contents(atPath: path),
              let probes = try? JSONDecoder().decode([Probe].self, from: data) else {
            print("✗ couldn't read probes at \(path)"); return
        }
        print("running \(probes.count) probes × \(reps) reps …\n")
        var latencies: [Double] = []
        var unstable: [String] = []
        var offMenuHits = 0

        for p in probes {
            var reads: [SpikeUnderstanding] = []
            for _ in 0..<reps {
                let (u, t) = await understand(p.utterance, context: p.context, instructions: instructions, menu: menu)
                if let u { reads.append(u); latencies.append(msValue(t)) }
            }
            let kinds = Set(reads.map { $0.kind.label })
            let stable = kinds.count <= 1
            if !stable { unstable.append(p.id) }
            offMenuHits += reads.reduce(0) { $0 + offMenu($1.apps, menu: menu).count }
            print("\(stable ? "  " : "⚠︎") [\(p.id)] \"\(p.utterance)\"" + (p.context != nil ? "  +ctx" : ""))
            if let first = reads.first { print("       \(fmt(first, menu: menu))") }
            if !stable { print("       kinds across reps: \(kinds.sorted().joined(separator: " / "))") }
        }

        print("\n──── pasteable summary ────")
        if !latencies.isEmpty {
            let s = latencies.sorted()
            print("latency: p50 \(Int(pct(s, 0.5)))ms  p95 \(Int(pct(s, 0.95)))ms  (n=\(latencies.count), menu=\(menu.count) apps)")
        }
        print("unstable kind: \(unstable.isEmpty ? "none" : unstable.joined(separator: ", "))")
        print("off-menu (hallucinated) app picks: \(offMenuHits)")
        print("───────────────────────────")
    }

    @available(macOS 26, *)
    static func understand(_ text: String, context: String?, instructions: String, menu: [String]) async -> (SpikeUnderstanding?, Duration) {
        let session = LanguageModelSession(instructions: instructions)
        var prompt = "Apps installed on this Mac:\n\(menu.joined(separator: ", "))\n\n"
        if let context, !context.isEmpty { prompt += "Context: \(context)\n" }
        prompt += "Intent: \"\(text)\""
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let u = try await session.respond(to: prompt, generating: SpikeUnderstanding.self).content
            return (u, clock.now - start)
        } catch {
            print("  ✗ error: \(error)")
            return (nil, clock.now - start)
        }
    }

    // MARK: helpers

    /// The app menu we feed the model: eval/apps.json if present, else a scan of the
    /// standard app directories. Hot-editable, so we can test "what if X isn't installed".
    static func loadMenu() -> [String] {
        if let data = FileManager.default.contents(atPath: "eval/apps.json"),
           let arr = try? JSONDecoder().decode([String].self, from: data), !arr.isEmpty {
            return arr
        }
        var names = Set<String>()
        for dir in ["/Applications", "/System/Applications", "\(NSHomeDirectory())/Applications"] {
            let items = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            for it in items where it.hasSuffix(".app") { names.insert(String(it.dropLast(4))) }
        }
        return names.sorted()
    }

    static func offMenu(_ apps: [String], menu: [String]) -> [String] {
        let lower = Set(menu.map { $0.lowercased() })
        return apps.filter { !lower.contains($0.lowercased()) }
    }

    static func loadInstructions(_ path: String?) -> String {
        for c in [path, "eval/prompt.txt"].compactMap({ $0 }) {
            if let data = FileManager.default.contents(atPath: c),
               let s = String(data: data, encoding: .utf8), !s.isEmpty {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return """
        You read a short statement of what someone is about to focus on, and pick which of \
        their apps they will use. You are given the list of apps installed on this Mac. \
        Return the kind of session, planned minutes (0 if none), the primary verb, the 1–3 \
        apps from the list they would use (exact names, empty if none fit; never invent one), \
        and your confidence. Do not add commentary.
        """
    }

    @available(macOS 26, *)
    static func fmt(_ u: SpikeUnderstanding, menu: [String]) -> String {
        let off = Set(offMenu(u.apps, menu: menu).map { $0.lowercased() })
        let apps = u.apps.map { off.contains($0.lowercased()) ? "\($0)✗" : $0 }.joined(separator: ", ")
        return "kind=\(u.kind.label)  min=\(u.minutes)  verb=\(u.verb.label)  apps=[\(apps)]  conf=\(u.confidence.label)"
    }

    static func ms(_ d: Duration) -> String { "\(Int(msValue(d)))ms" }
    static func msValue(_ d: Duration) -> Double {
        let c = d.components
        return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15
    }
    static func pct(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int((Double(sorted.count) * p).rounded(.down)))]
    }

    static func printUsage() {
        print("""
        usage:
          intentful-eval "<a prompt>" [--context "<memory blob>"]
          intentful-eval --probes eval/probes.json [--reps N]
          (optional) --instructions <path>   default: eval/prompt.txt
          app menu: eval/apps.json if present, else a scan of /Applications etc.
        """)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

@available(macOS 26, *)
extension SpikeKind {
    var label: String {
        switch self {
        case .deepWork: "deepWork"; case .communication: "communication"
        case .learning: "learning"; case .admin: "admin"; case .freePlay: "freePlay"
        }
    }
}
@available(macOS 26, *)
extension SpikeVerb {
    var label: String {
        switch self {
        case .check: "check"; case .write: "write"; case .communicate: "communicate"
        case .consume: "consume"; case .research: "research"; case .organize: "organize"
        case .build: "build"; case .relax: "relax"
        }
    }
}
@available(macOS 26, *)
extension SpikeConfidence {
    var label: String {
        switch self { case .high: "high"; case .medium: "medium"; case .low: "low" }
    }
}
