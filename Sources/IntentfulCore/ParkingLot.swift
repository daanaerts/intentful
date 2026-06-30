import Foundation

// MARK: - The kept-ideas store (MCP-GATE Phase 0)
//
// "park the good." When a focus session is running and a genuinely good but
// off-intent idea arrives — the additive case the AI surface introduces
// (MCP_EXPLORATION L18–27) — intentful CATCHES it instead of blocking it. A kept
// idea lands here and reliably comes back at a seam (session end / next start /
// end-of-day review).
//
// Science lock (science/brain_fry.md §2 / §5): we NEVER frame this as "free your
// mind" — Zeigarnik is debunked. Trust is built by RELIABLE RETURN, so the model is
// built to make return cheap and certain: an idea never auto-transitions out of
// `.kept`, and `pruneResolved` (the only remover) can never touch a still-kept idea.

/// Where in the product a kept idea was captured. (Wire names are exempt from the
/// jargon lock; these are internal — MCP-GATE §6.12.)
public enum KeptSource: String, Codable, Sendable, Equatable, CaseIterable {
    case spawnFork        // the native island fork ("now, or later?") — the human chose "later"
    case claudeInitiated  // Claude called park_vector itself (carries the verbatim prompt draft)
    case manual           // typed straight into intentful
    case offLane          // captured from an off-lane reach on the apps/sites surface
}

/// A kept idea's lifecycle. It NEVER auto-transitions out of `.kept`; only an
/// explicit user act (the triage ritual) resolves it — capture you can trust.
public enum KeptStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case kept           // still waiting — the only non-terminal state
    case done           // did it
    case scheduled      // gave it a time
    case droppedGently  // "let it go" — shame-free; never "deleted/discarded/trashed"
    case graduated      // became a focus intent of its own ("make it today's focus")

    /// Resolved == anything that has left the waiting state. Only resolved ideas are
    /// eligible for `pruneResolved`.
    public var isResolved: Bool { self != .kept }
}

/// One caught idea. `summary` is what Claude sent or the user typed; `capturedPrompt`
/// is the half-typed prompt kept verbatim (brain_fry §5) and is `""` when absent.
/// `keptFromIntent`/`keptFromKind` denormalize the intent the idea was kept FROM (so
/// the next-start seam can recall it), mirroring `CompletedSession.intentSummary`.
public struct KeptIdea: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var summary: String
    public var capturedPrompt: String
    public var capturedAt: Date
    public var keptFromIntent: String
    public var keptFromKind: IntentKind
    public var source: KeptSource
    public var status: KeptStatus
    public var resolvedAt: Date?       // stamped when it leaves `.kept`
    public var handoffNote: String?    // the scope guardrail: "→ linear" / "→ became a focus"
    public var resurfacedCount: Int    // anti-guilt-graveyard governor (≥3 → foreground for an explicit call)

    public init(id: UUID = UUID(), summary: String, capturedPrompt: String = "",
                capturedAt: Date, keptFromIntent: String = "", keptFromKind: IntentKind = .unknown,
                source: KeptSource = .spawnFork, status: KeptStatus = .kept,
                resolvedAt: Date? = nil, handoffNote: String? = nil, resurfacedCount: Int = 0) {
        self.id = id
        self.summary = summary
        self.capturedPrompt = capturedPrompt
        self.capturedAt = capturedAt
        self.keptFromIntent = keptFromIntent
        self.keptFromKind = keptFromKind
        self.source = source
        self.status = status
        self.resolvedAt = resolvedAt
        self.handoffNote = handoffNote
        self.resurfacedCount = resurfacedCount
    }

    // Tolerant decode — a missing field defaults instead of failing the load, and an
    // unknown enum rawValue falls back to a safe default, matching the rest of the
    // store (loss-resistant per backend conventions).
    private enum CodingKeys: String, CodingKey {
        case id, summary, capturedPrompt, capturedAt, keptFromIntent, keptFromKind,
             source, status, resolvedAt, handoffNote, resurfacedCount
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        capturedPrompt = try c.decodeIfPresent(String.self, forKey: .capturedPrompt) ?? ""
        capturedAt = try c.decodeIfPresent(Date.self, forKey: .capturedAt) ?? Date(timeIntervalSince1970: 0)
        keptFromIntent = try c.decodeIfPresent(String.self, forKey: .keptFromIntent) ?? ""
        keptFromKind = (try? c.decode(IntentKind.self, forKey: .keptFromKind)) ?? .unknown
        source = (try? c.decode(KeptSource.self, forKey: .source)) ?? .manual
        status = (try? c.decode(KeptStatus.self, forKey: .status)) ?? .kept
        resolvedAt = try c.decodeIfPresent(Date.self, forKey: .resolvedAt)
        handoffNote = try c.decodeIfPresent(String.self, forKey: .handoffNote)
        resurfacedCount = try c.decodeIfPresent(Int.self, forKey: .resurfacedCount) ?? 0
    }
}
