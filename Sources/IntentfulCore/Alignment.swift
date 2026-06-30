import Foundation

// MARK: - The on-device alignment verdict (MCP-GATE Phase 0; the judge lands in Phase 3)
//
// `check_alignment` asks: does THIS task fit the active focus session? The judge
// (`AlignmentJudge`, IntentfulIntelligence) is a two-stage TOPICAL classifier — an
// `NLEmbedding` cosine pre-gate that escalates only borderline cases to a
// `FoundationModels` call. These are the pure value types it returns plus the pure
// cosine it leans on, kept in Core so tests and the eval harness use them with no model.
//
// Science honesty (science/brain_fry.md design-impl 1): topical alignment is a PROXY
// for the real axis — *reactive* vs *intentional* spawning. A topically-divergent
// pivot can be fully intentional ("divergent-thinking gold", §5), so a `divergent`
// verdict only LEANS the fork; in v1 it never blocks. The costly error is a false
// `divergent` taxing an intentional pivot, so everything biases OPEN (`.aligned`).

/// What the judge concluded about a task vs the active intent.
public enum AlignmentVerdict: String, Codable, Sendable, Equatable, CaseIterable {
    case aligned    // fits the active intent — proceed, no fork
    case divergent  // off the active intent — LEAN the fork (never a block in v1; see header)
    case unsure     // borderline / no signal — treated as aligned downstream (fail-open)
}

/// Which stage settled the verdict — recorded on-device (the `alignmentLog`) to tune
/// the thresholds on real `now`/`later` ground truth (discharges ADR-0010's open τ work).
public enum AlignmentSource: String, Codable, Sendable, Equatable {
    case embedding     // Stage 1: the NLEmbedding cosine pre-gate decided
    case model         // Stage 2: the FoundationModels topical call decided
    case fallbackOpen  // no embedder + no model, or no active intent, or timeout → biased aligned
}

/// The judge's output. `confidence` is the full on-device float; the wire is only ever
/// allowed the coarse `confidenceBucket` (privacy: a permanent transcript byte stays
/// low-resolution — MCP-GATE §5.1 / R7). `similarity` is the Stage-1 cosine when computed.
public struct AlignmentResult: Codable, Equatable, Sendable {
    public var verdict: AlignmentVerdict
    public var confidence: Double      // 0…1
    public var source: AlignmentSource
    public var similarity: Double?     // the cosine, nil when Stage 1 was skipped

    public init(verdict: AlignmentVerdict, confidence: Double,
                source: AlignmentSource, similarity: Double? = nil) {
        self.verdict = verdict
        self.confidence = confidence
        self.source = source
        self.similarity = similarity
    }

    /// What the judge returns when it cannot decide: biased ALIGNED so a misread never
    /// taxes an intentional spawn (brain_fry design-impl 1; matches LaneFile's TTL
    /// fail-OPEN). Confidence 0 == "no signal", not "certain".
    public static let failOpen = AlignmentResult(verdict: .aligned, confidence: 0, source: .fallbackOpen)

    /// Coarsen the on-device float into the three buckets the wire may carry.
    public var confidenceBucket: Confidence {
        switch confidence {
        case ..<0.34: return .low
        case ..<0.67: return .medium
        default:      return .high
        }
    }
}

/// Cosine similarity of two equal-length embedding vectors, in [-1, 1] (≈[0, 1] for
/// NLEmbedding sentence vectors). We compute it OURSELVES rather than trust
/// `NLEmbedding.distance(_:distanceType:.cosine)`, whose 0…2 return is ambiguous —
/// own the metric (ADR-0010 precedent). Returns 0 for mismatched, empty, or zero-norm
/// vectors (a safe "no signal" → escalate or fail open).
public func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == b.count, !a.isEmpty else { return 0 }
    var dot = 0.0, na = 0.0, nb = 0.0
    for i in a.indices {
        dot += a[i] * b[i]
        na += a[i] * a[i]
        nb += b[i] * b[i]
    }
    guard na > 0, nb > 0 else { return 0 }
    return dot / (na.squareRoot() * nb.squareRoot())
}

// MARK: - The Stage-1 pre-gate thresholds (pure → testable; tuned on real data)

/// The two cosine cut points for the Stage-1 embedding pre-gate. Starting values are
/// honest first guesses (the ADR-0010 τ=0.6 precedent); the `alignmentLog` + the eval
/// harness tune them on real `now`/`later` ground truth. The band BETWEEN them escalates
/// to the model — kept generous so the cheap stage only decides the easy, confident cases.
public struct AlignmentThresholds: Sendable, Equatable {
    public var aligned: Double   // sim ≥ this → clearly on-topic
    public var drift: Double     // sim ≤ this → clearly off-topic
    public init(aligned: Double = 0.55, drift: Double = 0.30) {
        self.aligned = aligned
        self.drift = drift
    }
    public static let `default` = AlignmentThresholds()
}

/// Classify a Stage-1 cosine similarity, or return nil to ESCALATE to the model
/// (the borderline band). Pure — no embedder, no model — so the gate logic is unit
/// tested directly while the embedding itself stays in the actor.
public func stageOneVerdict(similarity: Double,
                            thresholds: AlignmentThresholds = .default) -> AlignmentVerdict? {
    if similarity >= thresholds.aligned { return .aligned }
    if similarity <= thresholds.drift { return .divergent }
    return nil
}

// MARK: - The private alignment replay log (Phase 3)

/// One judged `check_alignment`, recorded on-device for tuning the thresholds on real
/// data — the user's `now`/`later` choice is free ground truth. Same never-transmitted
/// tier as `SessionLogEntry.rawUtterance`: the intent + task text live here only to make
/// the falsifiers measurable; nothing is ever sent. Tolerant-decode like the rest of the store.
public enum AlignmentChoice: String, Codable, Sendable, Equatable {
    case now            // the human proceeded (or ignored the fork — same thing)
    case later          // the human kept it
    case none           // no fork was raised (aligned / no session) — no choice to record
}

public struct AlignmentLogEntry: Codable, Equatable, Sendable {
    public var when: Date
    public var callId: String          // the check_alignment id — so now/later lands on THIS entry, not `.last` (M1)
    public var intentSummary: String   // the active intent it was judged against (on-device only)
    public var taskSummary: String     // what Claude said it was about to do
    public var similarity: Double?     // the Stage-1 cosine (nil when skipped)
    public var source: AlignmentSource
    public var verdict: AlignmentVerdict
    public var confidence: Double
    public var choice: AlignmentChoice // the ground-truth label, when a fork was shown

    public init(when: Date, callId: String = "", intentSummary: String, taskSummary: String, similarity: Double?,
                source: AlignmentSource, verdict: AlignmentVerdict, confidence: Double,
                choice: AlignmentChoice = .none) {
        self.when = when; self.callId = callId; self.intentSummary = intentSummary; self.taskSummary = taskSummary
        self.similarity = similarity; self.source = source; self.verdict = verdict
        self.confidence = confidence; self.choice = choice
    }

    private enum CodingKeys: String, CodingKey {
        case when, callId, intentSummary, taskSummary, similarity, source, verdict, confidence, choice
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        when = try c.decodeIfPresent(Date.self, forKey: .when) ?? Date(timeIntervalSince1970: 0)
        callId = try c.decodeIfPresent(String.self, forKey: .callId) ?? ""
        intentSummary = try c.decodeIfPresent(String.self, forKey: .intentSummary) ?? ""
        taskSummary = try c.decodeIfPresent(String.self, forKey: .taskSummary) ?? ""
        similarity = try c.decodeIfPresent(Double.self, forKey: .similarity)
        source = (try? c.decode(AlignmentSource.self, forKey: .source)) ?? .fallbackOpen
        verdict = (try? c.decode(AlignmentVerdict.self, forKey: .verdict)) ?? .aligned
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 0
        choice = (try? c.decode(AlignmentChoice.self, forKey: .choice)) ?? .none
    }
}
