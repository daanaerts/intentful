import Foundation

// MARK: - Shaped lane (the resolver's output)

/// How sure we are about the lane we just shaped. Drives the inline UI register:
/// `high` → "start" is the hero; `medium` → a quiet "looks right? ＋/－"; `low`
/// → best guess + "shape it →" gently surfaced. Honest-when-humble (AI-SHAPING §6).
public enum Confidence: String, Codable, Sendable, Equatable { case high, medium, low }

/// Which layer of the resolver placed the lane — strongest (most specific) wins.
/// Ranked: a remembered *exact* intent beats a *neighbour* intent beats a learned
/// *kind* beats the cold-start usage prior beats the static base table. (AI-SHAPING
/// §1; the usage prior is Rung 1 — see `UsagePrior`.)
public enum LaneSource: String, Codable, Sendable, Equatable {
    case perIntentExact   // you've shaped THIS exact intent before
    case perIntentFuzzy   // you've shaped a near-identical intent before
    case perKindLearned   // you've corrected this KIND of intent before
    case coldStartUsage   // first sighting: apps from your behaviour (use-count ensemble)
    case kindBase         // the static kind→lane table only (no behavioural signal to lean on)
}

/// A built lane plus *why* — so the UI can be honest and edits know what they
/// override. Still carries the same `Plan` that `decide()` consumes; the extra
/// fields are advisory. (AI-SHAPING §1.)
public struct ShapedLane: Sendable, Equatable {
    public var intent: Intent
    public var plan: Plan
    public var confidence: Confidence
    public var source: LaneSource
    public init(intent: Intent, plan: Plan, confidence: Confidence, source: LaneSource) {
        self.intent = intent
        self.plan = plan
        self.confidence = confidence
        self.source = source
    }
}

// MARK: - Per-intent learning keys

public extension LearnedMapping {
    /// Prefix that marks a per-intent (vs per-kind) mapping. Per-intent keys live
    /// in the SAME `[LearnedMapping]` array as per-kind ones — purely additive, no
    /// schema bump (the `key` is a free string). (AI-SHAPING §3.)
    static let intentKeyPrefix = "intent:"

    /// The learning key for a specific intent — its normalized summary, namespaced.
    /// "Reply to the Q3 memo" and "reply q3 memo" collapse to the same key.
    static func intentKey(forSummary summary: String) -> String {
        intentKeyPrefix + LearnedMapping.normalizeSummary(summary)
    }

    /// Lowercase → strip punctuation → drop stopwords → collapse whitespace. The
    /// stable identity of an intent for learning + fuzzy matching.
    static func normalizeSummary(_ s: String) -> String {
        normalizedTokens(s).joined(separator: " ")
    }

    /// The normalized, stopword-free tokens of a summary — the unit of fuzzy match.
    static func normalizedTokens(_ s: String) -> [String] {
        let lowered = s.lowercased()
        let cleaned = String(lowered.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return cleaned.split(separator: " ").map(String.init).filter { !stopwords.contains($0) }
    }

    /// Small, deliberately conservative stopword set — function words that carry no
    /// intent identity. Kept tiny so we don't strip something meaningful.
    static let stopwords: Set<String> = [
        "the", "a", "an", "my", "to", "on", "for", "of", "and", "some", "in", "at", "with",
    ]
}

// MARK: - The lookup / resolver

/// Resolves which learned correction(s) apply to an intent and how confident that
/// makes the lane. Pure — no catalog, no model — so it's fully unit-testable; the
/// caller passes catalog-resolved targets in. (AI-SHAPING §1, §3, §6.)
public enum LearnedLookup {
    /// The Sørensen–Dice fuzzy-match threshold for "is this the same intent?"
    /// Below this, a stored intent is a different task. Tuned by probe; see §3/§8.
    public static let fuzzyThreshold = 0.6

    /// Overlay a mapping's corrections onto a plan: its `allow` joins `openFreely`
    /// (and is lifted out of `waits`); its `block` is removed from `openFreely` and
    /// joins `waits`. Matched via `TargetMatcher`, never `==`. (Mirrors the old
    /// `applyLearned`, extracted so per-kind and per-intent share one path.)
    public static func overlay(_ plan: Plan, with m: LearnedMapping) -> Plan {
        var open = plan.openFreely
        for t in m.allow where !TargetMatcher.matches(t, anyOf: open) { open.append(t) }
        open.removeAll { TargetMatcher.matches($0, anyOf: m.block) }
        var waits = plan.waits
        for t in m.block where !TargetMatcher.matches(t, anyOf: waits) { waits.append(t) }
        // never let a target sit in both lists — open always wins.
        waits.removeAll { w in open.contains { TargetMatcher.matches(w, $0) } }
        return Plan(openFreely: open, waits: waits, blocked: plan.blocked)
    }

    /// The strongest per-intent mapping for this summary: exact key first, else the
    /// best fuzzy neighbour at/above the threshold. Returns nil if neither.
    public static func bestPerIntent(_ learned: [LearnedMapping], summary: String)
        -> (mapping: LearnedMapping, exact: Bool)?
    {
        let key = LearnedMapping.intentKey(forSummary: summary)
        if let exact = learned.first(where: { $0.key == key }) { return (exact, true) }

        let tokens = LearnedMapping.normalizedTokens(summary)
        guard !tokens.isEmpty else { return nil }
        var best: (LearnedMapping, Double)?
        for m in learned where m.key.hasPrefix(LearnedMapping.intentKeyPrefix) {
            let other = m.key.dropFirst(LearnedMapping.intentKeyPrefix.count).split(separator: " ").map(String.init)
            let score = diceCoefficient(tokens, other)
            if score >= fuzzyThreshold, score > (best?.1 ?? 0) { best = (m, score) }
        }
        return best.map { ($0.0, false) }
    }

    /// Apply learned corrections to a base plan and report how the lane was shaped.
    /// Order: per-kind first (weak), then per-intent on top (strong) so the more
    /// specific memory has the final say on any conflicting target.
    ///
    /// `usageCandidates` (Rung 1) are the user's installed apps with their behavioural
    /// signals, passed in as plain data (AI-SHAPING §1 — the resolver never reads the
    /// system). On a genuine cold start (no per-intent and no per-kind memory) they
    /// replace the base table's famous-app guess with what the user actually uses. The
    /// learned layers always win, so a single correction permanently overrides the prior.
    public static func resolve(base: Plan, kind: IntentKind, summary: String,
                               learned: [LearnedMapping],
                               usageCandidates: [UsageCandidate] = [])
        -> (plan: Plan, confidence: Confidence, source: LaneSource)
    {
        var plan = base
        var source: LaneSource = .kindBase

        if let perKind = learned.first(where: { $0.key == kind.rawValue }) {
            plan = overlay(plan, with: perKind)
            source = .perKindLearned
        }
        if let (perIntent, exact) = bestPerIntent(learned, summary: summary) {
            plan = overlay(plan, with: perIntent)
            source = exact ? .perIntentExact : .perIntentFuzzy
        }

        // Cold start only — nothing learned applied. Swap the base table's famous apps
        // for the behavioural pick (the spike showed the famous list *hurts*: cold 3.43).
        if source == .kindBase {
            let coldApps = UsagePrior.coldStartApps(summary: summary, kind: kind, candidates: usageCandidates)
            if !coldApps.isEmpty {
                plan = replacingApps(plan, with: coldApps)
                source = .coldStartUsage
            }
        }

        return (plan, confidence(for: source, kind: kind), source)
    }

    /// Swap the *apps* in a plan's open lane for the cold-start picks, keeping its
    /// sites and waits (the social pack) intact. The picks already carry real bundle
    /// ids; `finalize()` still unions the safelist and strips kryptonite downstream.
    static func replacingApps(_ plan: Plan, with apps: [Target]) -> Plan {
        let sites = plan.openFreely.filter { $0.type != .app }
        return Plan(openFreely: apps + sites, waits: plan.waits, blocked: plan.blocked)
    }

    /// Map the strongest contributing source → how confident we present it. Real
    /// memory (exact intent or a corrected kind) → high; a fuzzy neighbour, a
    /// grounded cold-start guess, or a known-kind base → medium; only the base for an
    /// *unknown* kind → low. The cold-start usage prior is a *guess* (better than
    /// famous, but still our first try), so it's honestly medium, not high.
    static func confidence(for source: LaneSource, kind: IntentKind) -> Confidence {
        switch source {
        case .perIntentExact, .perKindLearned: return .high
        case .perIntentFuzzy, .coldStartUsage: return .medium
        case .kindBase:                        return kind == .unknown ? .low : .medium
        }
    }

    /// Sørensen–Dice over token *sets* (bag-free): 2·|A∩B| / (|A|+|B|). 1.0 == same
    /// tokens; 0 == disjoint. Order-insensitive, which is what we want for summaries.
    static func diceCoefficient(_ a: [String], _ b: [String]) -> Double {
        let sa = Set(a), sb = Set(b)
        guard !sa.isEmpty, !sb.isEmpty else { return 0 }
        let inter = sa.intersection(sb).count
        return (2.0 * Double(inter)) / Double(sa.count + sb.count)
    }
}
