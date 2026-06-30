import Foundation
import IntentfulCore
import FoundationModels

// The model UNDERSTANDS only — kind + minutes. Structured via guided generation
// so the output is typed, not leaky text. We deliberately do NOT ask it to pick
// the lane: the small on-device model over-selects (it'll allow-list almost
// everything), so rules + learned + user-confirm own the actual allow/block list.
@available(macOS 26, *)
@Generable
enum LLMKind { case deepWork, communication, learning, admin, freePlay }

@available(macOS 26, *)
@Generable
struct IntentUnderstanding {
    @Guide(description: "the kind of focus session") var kind: LLMKind
    @Guide(description: "planned length in minutes; 0 if no time is stated") var minutes: Int
}

/// Hybrid: the on-device LLM classifies the intent (kind + minutes); rules build
/// the lane for that kind, then the user's learned corrections are applied. Falls
/// back fully to rules if the model is unavailable or errors — the gate never
/// depends on the model succeeding.
public actor HybridIntentParser {
    private let rules = RuleBasedIntentParser()
    public init() {}

    public func prepare(_ text: String, learned: [LearnedMapping] = [],
                        usageCandidates: [UsageCandidate] = []) async -> (Intent, Plan) {
        let lane = await shape(text, learned: learned, usageCandidates: usageCandidates)
        return (lane.intent, lane.plan)
    }

    /// Synchronous rules+learned preparation — no LLM, so it returns instantly.
    /// Used to paint the shaping screen the moment the user taps "start in ten";
    /// the async `prepare` can then quietly refine the kind/lane in the background.
    public nonisolated static func prepareInstant(_ text: String, learned: [LearnedMapping] = [],
                                                  usageCandidates: [UsageCandidate] = []) -> (Intent, Plan) {
        let lane = shapeInstant(text, learned: learned, usageCandidates: usageCandidates)
        return (lane.intent, lane.plan)
    }

    /// The full async shape: LLM corrects kind + duration, then the layered resolver
    /// builds the lane and reports its confidence/source. (AI-SHAPING §1.) The cold-
    /// start usage prior (`usageCandidates`) grounds the first guess in behaviour.
    public func shape(_ text: String, learned: [LearnedMapping] = [],
                      usageCandidates: [UsageCandidate] = []) async -> ShapedLane {
        var intent = rules.parse(text)

        // Let the model correct the kind (rules over-trigger on keywords like
        // "slack" in "no slack") and pull a clean duration.
        if #available(macOS 26, *), let u = await understand(text) {
            intent.kind = map(u.kind)
            if u.minutes > 0 { intent.plannedDuration = TimeInterval(u.minutes * 60) }
        }
        return Self.resolveLane(intent, learned: learned, usageCandidates: usageCandidates)
    }

    /// Synchronous rules+learned shape — no LLM, returns instantly with confidence.
    /// The inline "shaped this" float paints this first; `shape` then refines it.
    public nonisolated static func shapeInstant(_ text: String, learned: [LearnedMapping] = [],
                                                usageCandidates: [UsageCandidate] = []) -> ShapedLane {
        resolveLane(RuleBasedIntentParser().parse(text), learned: learned, usageCandidates: usageCandidates)
    }

    /// Build the lane for an (already-classified) intent: rules base → layered
    /// learned overlay (per-kind, then per-intent exact/fuzzy) → cold-start usage
    /// prior (when nothing learned applies) → confidence.
    private nonisolated static func resolveLane(_ intent: Intent, learned: [LearnedMapping],
                                                usageCandidates: [UsageCandidate]) -> ShapedLane {
        let base = RuleBasedIntentParser().basePlan(for: intent)
        let r = LearnedLookup.resolve(base: base, kind: intent.kind, summary: intent.summary,
                                      learned: learned, usageCandidates: usageCandidates)
        return ShapedLane(intent: intent, plan: r.plan, confidence: r.confidence, source: r.source)
    }

    @available(macOS 26, *)
    private func understand(_ text: String) async -> IntentUnderstanding? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: """
        Classify the user's stated focus intent. Return its kind and the planned length \
        in minutes (0 if no time is stated). Do not add commentary.
        """)
        do { return try await session.respond(to: "Intent: \"\(text)\"", generating: IntentUnderstanding.self).content }
        catch { return nil }
    }

    @available(macOS 26, *)
    private func map(_ k: LLMKind) -> IntentKind {
        switch k {
        case .deepWork: return .deepWork
        case .communication: return .communication
        case .learning: return .learning
        case .admin: return .admin
        case .freePlay: return .freePlay
        }
    }
}
