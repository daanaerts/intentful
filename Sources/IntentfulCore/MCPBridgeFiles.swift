import Foundation

// MARK: - MCP relay ⟷ app file IPC contracts (MCP-GATE Phase 0; wiring lands in Phase 4)
//
// `intentful-mcp` is a dumb, network-free relay; the app is the brain. They talk
// through small atomic JSON files in a SINGLE FLAT directory (`…/intentful/mcp/`) —
// the same idiom `intentful-bridge` uses for `lane.json`.
//
// FLAT, with type-prefixed filenames, NOT subdirectories: a DispatchSource directory
// watch (the app's `MCPEventBridge`, Phase 4) only fires for entries created DIRECTLY
// in the watched dir — a file in a subdir mutates the *subdir's* vnode, not the watched
// one, so the watcher would never wake (MCP-GATE §2.1 blocker fix).
//
// Time fields are epoch seconds (`Double`), matching the bridge's `heartbeat` and the
// §4.3 contract — so the relay's JSON stays trivial (no date-strategy coupling). Tier 0:
// NO intent text is ever written into any file the relay can read.

/// app → relay. The cheap session projection the relay reads to answer `intent_status`
/// and to gate `check_alignment` (stale heartbeat ⇒ fail OPEN). `intent` is present
/// ONLY under Tier 1.
public struct MCPStatus: Codable, Equatable, Sendable {
    public static let schema = "intentful.mcp.status.v1"
    public var schema: String
    public var active: Bool
    public var tier: Int
    public var startedAt: Double?
    public var heartbeat: Double
    public var intent: String?

    public init(active: Bool, tier: Int, startedAt: Double?, heartbeat: Double, intent: String? = nil) {
        self.schema = MCPStatus.schema
        self.active = active
        self.tier = tier
        self.startedAt = startedAt
        self.heartbeat = heartbeat
        self.intent = intent
    }

    /// Fresh == the app stamped within `statusTTL`. Stale ⇒ the relay fails OPEN, so a
    /// crashed/force-quit app can never leave a Claude session wedged (the LaneFile idiom).
    public func isFresh(now: Double) -> Bool { now - heartbeat < MCPFiles.statusTTL }
}

/// relay → app. The new-thread *sensor*: dropped on `initialize`. The app records
/// presence; in v1 a bare session never raises a fork (MCP-GATE §3 Phase 4 / R9).
public struct MCPSession: Codable, Equatable, Sendable {
    public static let schema = "intentful.mcp.session.v1"
    public var schema: String
    public var clientSessionId: String
    public var clientName: String
    public var root: String
    public var connectedAt: Double
    public var heartbeat: Double

    public init(clientSessionId: String, clientName: String, root: String,
                connectedAt: Double, heartbeat: Double) {
        self.schema = MCPSession.schema
        self.clientSessionId = clientSessionId
        self.clientName = clientName
        self.root = root
        self.connectedAt = connectedAt
        self.heartbeat = heartbeat
    }
}

/// relay → app. A `check_alignment` call: carries the task summary for the in-app judge.
public struct MCPRequest: Codable, Equatable, Sendable {
    public static let schema = "intentful.mcp.request.v1"
    public var schema: String
    public var callId: String
    public var clientSessionId: String
    public var taskSummary: String
    public var createdAt: Double
    public var expiresAt: Double

    public init(callId: String, clientSessionId: String, taskSummary: String,
                createdAt: Double, expiresAt: Double) {
        self.schema = MCPRequest.schema
        self.callId = callId
        self.clientSessionId = clientSessionId
        self.taskSummary = taskSummary
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }
}

/// app → relay. The terse verdict. No intent, no coaching in Tier 0; `confidence` is
/// additive (Tier 1 only) and is the coarse bucket, never the on-device float.
public struct MCPReply: Codable, Equatable, Sendable {
    public static let schema = "intentful.mcp.reply.v1"
    public var schema: String
    public var callId: String
    public var verdict: AlignmentVerdict
    public var decidedAt: Double
    public var confidence: Confidence?

    public init(callId: String, verdict: AlignmentVerdict, decidedAt: Double, confidence: Confidence? = nil) {
        self.schema = MCPReply.schema
        self.callId = callId
        self.verdict = verdict
        self.decidedAt = decidedAt
        self.confidence = confidence
    }
}

/// relay → app. The DURABLE `park_vector` inbox record. The intent text is deliberately
/// ABSENT — the app fills the intent context at ingest (Tier 0 keeps it on-device). The
/// app reconciles these on launch, so a park dropped while the app is down is never lost.
public struct ParkInbox: Codable, Equatable, Sendable {
    public static let schema = "intentful.park.v1"
    public var schema: String
    public var id: UUID
    public var summary: String
    public var capturedPrompt: String
    public var source: KeptSource
    public var capturedAt: Double

    public init(id: UUID = UUID(), summary: String, capturedPrompt: String = "",
                source: KeptSource = .claudeInitiated, capturedAt: Double) {
        self.schema = ParkInbox.schema
        self.id = id
        self.summary = summary
        self.capturedPrompt = capturedPrompt
        self.source = source
        self.capturedAt = capturedAt
    }

    // Tolerant decode — UNLIKE the transient wire types above, this is the DURABLE,
    // never-lost record (a park dropped while the app is down is reconciled on launch,
    // §4.4/R2). It must fail OPEN: a partial / older / cross-version file still ingests
    // rather than throwing (which would strand the file un-deleted forever). Note that
    // synthesized Codable does NOT apply the init defaults above — a missing key throws —
    // which is exactly why this is hand-rolled, matching `KeptIdea`/`MCPExchange`.
    private enum CodingKeys: String, CodingKey { case schema, id, summary, capturedPrompt, source, capturedAt }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(String.self, forKey: .schema) ?? ParkInbox.schema
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        capturedPrompt = try c.decodeIfPresent(String.self, forKey: .capturedPrompt) ?? ""
        source = (try? c.decode(KeptSource.self, forKey: .source)) ?? .claudeInitiated
        capturedAt = try c.decodeIfPresent(Double.self, forKey: .capturedAt) ?? 0
    }
}

/// hook → app. A new-thread "spawn" event from a Claude Code SessionStart hook
/// (MCP-GATE Phase 4.5). Task-less — there's no prompt yet at session-open — so the app
/// raises a quiet re-anchor nudge ("new thread · focusing on {intent}"), never a capture.
/// `source` is the hook's startup/resume/clear (we skip compaction upstream).
public struct SpawnEvent: Codable, Equatable, Sendable {
    public static let schema = "intentful.spawn.v1"
    public var schema: String
    public var id: UUID
    public var source: String   // "startup" / "resume" / "clear"
    public var at: Double
    public init(id: UUID = UUID(), source: String, at: Double) {
        self.schema = SpawnEvent.schema
        self.id = id; self.source = source; self.at = at
    }
}

// MARK: - The flat-directory IPC helpers

/// Pure, best-effort file I/O for the MCP IPC directory — a sibling of `LaneFile`.
/// No watchers, no polling, no process logic here (that's Phase 4); just the path
/// scheme, atomic read/write, listing, and the TTL constants both sides agree on.
public enum MCPFiles {
    /// Heartbeat freshness window for `status.json`. ≈ 2× the app's 15s re-stamp; past
    /// it the relay treats the session as over and fails OPEN (LaneFile/bridge TTL idiom).
    public static let statusTTL: Double = 30
    /// How long the relay waits for the app's verdict before failing open to "continue"
    /// — judge latency ONLY, never the human's now/later (that happens on the island).
    public static let judgeTTL: Double = 2.5
    /// Orphaned req_/reply_ files older than this are swept (the caller already failed open).
    public static let reapAfter: Double = 60

    public static let statusFile = "status.json"
    public static let requestPrefix = "req_"
    public static let replyPrefix = "reply_"
    public static let sessionPrefix = "sess_"
    public static let parkPrefix = "park_"
    public static let spawnPrefix = "spawn_"   // SessionStart-hook new-thread events (Phase 4.5)

    /// The single FLAT IPC directory: `~/Library/Application Support/intentful/mcp/`.
    /// `base` is injectable so a future (Phase-5) sandboxed relay can supply a
    /// real-home-derived root instead of the sandbox container's Application Support
    /// (MCP-GATE §5.2 / R6); the app passes nil and gets the standard path.
    public static func dir(base: URL? = nil) -> URL {
        // INTENTFUL_MCP_DIR overrides the directory outright (the full mcp/ path) — used by
        // the smoke test for hermetic runs, and available to a future sandboxed relay that
        // must point at the real home rather than its container (MCP-GATE §5.2 / R6).
        if base == nil, let p = ProcessInfo.processInfo.environment["INTENTFUL_MCP_DIR"], !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        let root = base ?? defaultRoot()
        return root.appendingPathComponent("mcp", isDirectory: true)
    }

    private static func defaultRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("intentful", isDirectory: true)
    }

    public static func url(_ filename: String, base: URL? = nil) -> URL {
        dir(base: base).appendingPathComponent(filename)
    }

    /// Atomic, best-effort write of a Codable wire record — never throws into the caller
    /// (the LaneFile idiom). Pretty + sorted so the IPC is inspectable on disk. Returns
    /// whether the bytes landed (the durability signal `park_vector` waits on, §4.4).
    @discardableResult
    public static func write<T: Encodable>(_ value: T, to filename: String, base: URL? = nil) -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(value) else { return false }
        let target = url(filename, base: base)
        try? FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: target, options: .atomic)) != nil
    }

    /// Decode a wire record, or nil if absent/unreadable (a safe miss — fail open / skip).
    public static func read<T: Decodable>(_ type: T.Type, from filename: String, base: URL? = nil) -> T? {
        guard let data = try? Data(contentsOf: url(filename, base: base)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Filenames in the flat dir carrying `prefix` (e.g. every pending req_ file), sorted.
    public static func names(withPrefix prefix: String, base: URL? = nil) -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: dir(base: base).path)) ?? []
        return items.filter { $0.hasPrefix(prefix) }.sorted()
    }

    public static func delete(_ filename: String, base: URL? = nil) {
        try? FileManager.default.removeItem(at: url(filename, base: base))
    }

    // Per-id filenames so each in-flight call/park/session is its own atomic file —
    // no shared array for concurrent relays to race on (MCP-GATE R5). EVERY id goes
    // through `safe()`: a stray "/" in any token would route the file into a subdir and
    // silently break the flat-dir watch invariant (§2.1) — or escape `mcp/` entirely.
    public static func requestName(_ callId: String) -> String { requestPrefix + safe(callId) + ".json" }
    public static func replyName(_ callId: String) -> String { replyPrefix + safe(callId) + ".json" }
    public static func parkName(_ id: String) -> String { parkPrefix + safe(id) + ".json" }
    public static func spawnName(_ id: String) -> String { spawnPrefix + safe(id) + ".json" }
    public static func sessionName(_ clientSessionId: String) -> String { sessionPrefix + safe(clientSessionId) + ".json" }

    /// Make an id a safe single path component. A `clientSessionId` carries path
    /// separators ("claude-code:/Users/…:pid-4821"); call ids / uuids shouldn't, but we
    /// sanitize all of them so a flat filename is guaranteed.
    static func safe(_ s: String) -> String {
        String(s.map { ($0 == "/" || $0 == ":" || $0 == " " || $0 == ".") ? "_" : $0 })
    }
}
