import Foundation

// MARK: - The private replay log (Rung 4)
//
// Loop 2 of the strategy (STRATEGY.md §"Loop 2"): a private, on-device record of
// every shaped session — what we predicted vs what the user confirmed — so the
// METHOD itself can keep improving on real data without experimenting on the user.
// One tiny tuple per started session. It rides `StateStore` (local JSON), is never
// transmitted, and is the only thing that makes the falsifiers measurable on real
// dogfood streams (FINDINGS.md "Named falsifiers"):
//   1. does real `kMDItemUseCount` rank the *confirmed* tool first? (predicted vs
//      confirmed on cold-start sightings answers this directly)
//   2. how often does the user name the tool in the utterance?
// Export it with the CLI (`intentful export-log`) and replay through
// eval/personalization/replay.py.

/// The four time-of-day buckets the spike used (`sim.TOD_BUCKETS`) — a confound the
/// behavioural methods split on (the same words can mean different lanes morning vs
/// evening). Calendar-injectable so it's pure + testable.
public enum TimeOfDay: String, Codable, Sendable, CaseIterable, Equatable {
    case morning, afternoon, evening, night

    /// Bucket a moment by local hour: night [22–5), morning [5–12), afternoon
    /// [12–17), evening [17–22).
    public static func from(_ date: Date, calendar: Calendar = .current) -> TimeOfDay {
        let h = calendar.component(.hour, from: date)
        switch h {
        case 5..<12:  return .morning
        case 12..<17: return .afternoon
        case 17..<22: return .evening
        default:      return .night
        }
    }
}

/// One started, *shaped* session: the prediction, the confirmation, and the context
/// needed to replay it. Favourites/recall starts are intentionally NOT logged here —
/// they're user-pinned, not predictions the algorithm made, so they'd dilute the
/// correction metrics. Tolerant-decode like the rest of the store.
public struct SessionLogEntry: Codable, Equatable, Sendable {
    public var when: Date
    public var tod: TimeOfDay
    public var rawUtterance: String        // exactly what the user typed (the falsifier-2 source)
    public var summary: String             // the duration-stripped key the app learns on — replay groups
                                           // repeats by THIS (so "x for 45m" and "x" are one intent)
    public var kind: IntentKind
    public var source: LaneSource          // which layer placed the lane (coldStartUsage == the prior fired)
    public var confidence: Confidence
    public var predicted: [Target]         // the lane we showed (apps + sites), before edits
    public var confirmed: [Target]         // the lane the user started with (apps + sites), after edits

    public init(when: Date, tod: TimeOfDay, rawUtterance: String, summary: String, kind: IntentKind,
                source: LaneSource, confidence: Confidence,
                predicted: [Target], confirmed: [Target]) {
        self.when = when
        self.tod = tod
        self.rawUtterance = rawUtterance
        self.summary = summary
        self.kind = kind
        self.source = source
        self.confidence = confidence
        self.predicted = predicted
        self.confirmed = confirmed
    }

    // Tolerant decode — a missing field defaults instead of failing the load, matching
    // every other persisted type. Unknown enum rawValues fall back to a safe default
    // so an older log never blocks a newer build (or vice-versa).
    private enum CodingKeys: String, CodingKey {
        case when, tod, rawUtterance, summary, kind, source, confidence, predicted, confirmed
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        when = try c.decodeIfPresent(Date.self, forKey: .when) ?? Date(timeIntervalSince1970: 0)
        rawUtterance = try c.decodeIfPresent(String.self, forKey: .rawUtterance) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        predicted = try c.decodeIfPresent([Target].self, forKey: .predicted) ?? []
        confirmed = try c.decodeIfPresent([Target].self, forKey: .confirmed) ?? []
        // Enums: a missing OR unrecognised rawValue falls back to a safe default, so a
        // log written by another build never blocks the load.
        tod = (try? c.decode(TimeOfDay.self, forKey: .tod)) ?? .morning
        kind = (try? c.decode(IntentKind.self, forKey: .kind)) ?? .unknown
        source = (try? c.decode(LaneSource.self, forKey: .source)) ?? .kindBase
        confidence = (try? c.decode(Confidence.self, forKey: .confidence)) ?? .low
    }
}

/// The JSON shape `intentful export-log` writes and eval/personalization/replay.py
/// reads. Versioned so the adapter can refuse a shape it doesn't understand.
public struct SessionLogExport: Codable, Equatable, Sendable {
    public static let schema = "intentful.sessionlog.v1"
    public var schema: String
    public var exportedAt: Date
    public var entries: [SessionLogEntry]

    public init(exportedAt: Date, entries: [SessionLogEntry]) {
        self.schema = SessionLogExport.schema
        self.exportedAt = exportedAt
        self.entries = entries
    }

    /// Encode as pretty, stable JSON (ISO-8601 dates) — the same conventions as the
    /// state file, so the export is human-inspectable and diffable.
    public func json() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }
}
