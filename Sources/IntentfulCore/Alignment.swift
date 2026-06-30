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
