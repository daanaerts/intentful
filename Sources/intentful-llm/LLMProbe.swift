import Foundation
import IntentfulCore
import IntentfulIntelligence

// Exercises the REAL production chain the app uses: HybridIntentParser.prepare()
// (rules parse -> on-device LLM corrects kind+minutes -> rules build the lane for
// that kind -> learned deltas -> full fallback if the model is unavailable).
// This is the end-to-end proof.

@main
struct HybridProbe {
    static func main() async {
        let parser = HybridIntentParser()
        let intents = [
            "write the Q3 memo for 45 min",
            "knock out the auth refactor, no slack",
            "reply to emails for half an hour",
            "doomscroll but cap me at 20 min",
            "research swiftui layout systems",
        ]

        print("exercising HybridIntentParser on \(intents.count) intents…\n")
        for text in intents {
            let clock = ContinuousClock()
            let start = clock.now
            let (intent, plan) = await parser.prepare(text)
            let elapsed = clock.now - start
            let mins = intent.plannedDuration.map { "\(Int($0 / 60))m" } ?? "open"
            print("• \(text)")
            print("  kind=\(intent.kind.rawValue)  duration=\(mins)  (\(elapsed))")
            print("  open:  \(plan.openFreely.map(\.name).joined(separator: ", "))")
            print("  waits: \(plan.waits.map(\.name).joined(separator: ", "))")
            print()
        }

        print("— learning applied (deepWork: +figma.com, −github.com) —")
        let learned = [LearnedMapping(key: "deepWork",
                                      allow: [Target(type: .site, name: "figma.com")],
                                      block: [Target(type: .site, name: "github.com")])]
        let (_, lp) = await parser.prepare("write the Q3 memo for 45 min", learned: learned)
        print("  open: \(lp.openFreely.map(\.name).joined(separator: ", "))")
    }
}
