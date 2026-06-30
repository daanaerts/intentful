import Foundation
import NaturalLanguage
import IntentfulCore
import FoundationModels

// The on-device alignment judge (MCP-GATE Phase 3). Answers check_alignment: does
// THIS task fit the active focus? Two stages, cheapest first:
//   1. NLEmbedding cosine pre-gate — settles the confident cases instantly, on-device.
//   2. FoundationModels topical call — ONLY the borderline band escalates.
// Mirrors HybridIntentParser's discipline: availability-gated, ALWAYS a full fallback,
// and the gate never depends on a model succeeding. Runs IN THE APP, never in the
// stdio relay — so the intent text stays inside intentful's trust boundary (the only
// thing that crosses to Claude is the terse verdict). MCP-GATE §2.2 / §C.
//
// The verdict only LEANS the fork; it never blocks (brain_fry design-impl 1). The
// costly error is a false `divergent` taxing an intentional pivot, so EVERY uncertainty
// — no embedder, no model, no intent, timeout — biases `.aligned` (`AlignmentResult.failOpen`).

@available(macOS 26, *)
@Generable
struct TopicJudgement {
    @Guide(description: "true if the new task is part of the SAME topic/focus as the stated session; false if it's a different topic")
    var onTopic: Bool
    @Guide(description: "how clear-cut that call is, 0.0 (a coin-flip) to 1.0 (obvious)")
    var clarity: Double
}

public actor AlignmentJudge {
    private let thresholds: AlignmentThresholds
    // The sentence embedder is loaded once, lazily (it's heavy). `loaded` distinguishes
    // "not yet tried" from "tried and unavailable on this OS".
    private var embedder: NLEmbedding?
    private var embedderLoaded = false
    // Cache the active intent's vector — it's the same across every check in a session.
    private var cachedIntent: String?
    private var cachedIntentVector: [Double]?

    public init(thresholds: AlignmentThresholds = .default) { self.thresholds = thresholds }

    /// Judge a task summary against the active intent. Pure-ish: no I/O beyond the
    /// on-device models. Always returns (never throws); biases `.aligned` on any doubt.
    public func judge(_ taskSummary: String, against intent: String) async -> AlignmentResult {
        let task = taskSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let focus = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty, !focus.isEmpty else { return .failOpen }

        // Stage 1 — the cheap cosine pre-gate.
        if let sim = similarity(task: task, intent: focus) {
            if let verdict = stageOneVerdict(similarity: sim, thresholds: thresholds) {
                return AlignmentResult(verdict: verdict, confidence: confidence(verdict, sim: sim),
                                       source: .embedding, similarity: sim)
            }
            // Borderline → Stage 2. If the model can't decide, fail OPEN (keep the sim for the log).
            if let m = await modelVerdict(task: task, intent: focus) {
                return AlignmentResult(verdict: m.verdict, confidence: m.confidence, source: .model, similarity: sim)
            }
            return AlignmentResult(verdict: .aligned, confidence: 0, source: .fallbackOpen, similarity: sim)
        }

        // No embedder on this OS — try the model alone, else fail open.
        if let m = await modelVerdict(task: task, intent: focus) {
            return AlignmentResult(verdict: m.verdict, confidence: m.confidence, source: .model, similarity: nil)
        }
        return .failOpen
    }

    // MARK: Stage 1 — embeddings

    private func similarity(task: String, intent: String) -> Double? {
        guard let emb = loadEmbedder() else { return nil }
        if cachedIntent != intent { cachedIntent = intent; cachedIntentVector = emb.vector(for: intent) }
        guard let iv = cachedIntentVector, let tv = emb.vector(for: task) else { return nil }
        return cosineSimilarity(iv, tv)
    }

    private func loadEmbedder() -> NLEmbedding? {
        if !embedderLoaded { embedderLoaded = true; embedder = NLEmbedding.sentenceEmbedding(for: .english) }
        return embedder
    }

    /// Embedding-decided confidence: how far past the threshold the cosine sits. Higher
    /// similarity ⇒ surer it's aligned; lower ⇒ surer it's divergent. (The wire only
    /// ever carries the coarse `confidenceBucket`.)
    private func confidence(_ verdict: AlignmentVerdict, sim: Double) -> Double {
        switch verdict {
        case .aligned:   return min(1, max(0, sim))
        case .divergent: return min(1, max(0, 1 - sim))
        case .unsure:    return 0
        }
    }

    // MARK: Stage 2 — the topical model (borderline only)

    private func modelVerdict(task: String, intent: String) async -> (verdict: AlignmentVerdict, confidence: Double)? {
        guard #available(macOS 26, *) else { return nil }
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: """
        You classify whether a new task is on the SAME TOPIC as a stated focus. This is a \
        topical-similarity judgement only — not a judgement of importance, quality, or whether \
        the task is worth doing. Return onTopic and a clarity from 0 to 1. Do not add commentary.
        """)
        let prompt = "Focus: \"\(intent)\". New task: \"\(task)\". Is the new task part of the same focus topic?"
        guard let c = try? await session.respond(to: prompt, generating: TopicJudgement.self).content else {
            return nil
        }
        // Require real clarity before calling it divergent (the costly error), else give
        // the benefit of the doubt — fail toward aligned (brain_fry design-impl 1).
        if !c.onTopic && c.clarity >= 0.5 { return (.divergent, c.clarity) }
        return (.aligned, c.onTopic ? c.clarity : 0.3)
    }
}
