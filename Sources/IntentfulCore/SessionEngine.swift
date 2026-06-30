import Foundation

/// Everything we persist between launches. This is what gets written as
/// human-readable JSON so it's inspectable from outside the app.
public struct PersistedState: Codable, Equatable, Sendable {
    /// Schema version, so an evolving format can migrate deliberately instead of
    /// silently resetting. Bump it when a change isn't backward-tolerant; files
    /// written before this field existed read as v1.
    public static let currentVersion = 1

    public var version: Int
    public var settings: Settings
    public var session: SessionState
    public var log: [CompletedSession]
    /// The private replay log (Rung 4): one record per shaped session start. Additive,
    /// on-device, never transmitted. Files written before it existed read as [].
    public var sessionLog: [SessionLogEntry]
    /// The kept-ideas store (MCP-GATE Phase 0): ideas caught mid-session, awaiting a seam.
    /// Additive, on-device. Files written before it existed read as [].
    public var keptIdeas: [KeptIdea]
    /// The MCP audit log (MCP-GATE Phase 0): one row per MCP exchange, verbatim, for the
    /// "what crossed" inspector. Additive, on-device, rolling-capped by the engine.
    public var mcpAudit: [MCPExchange]
    /// The private alignment replay log (MCP-GATE Phase 3): one record per judged
    /// `check_alignment`, with the user's now/later choice as ground truth for tuning τ.
    /// Additive, on-device, never transmitted, rolling-capped.
    public var alignmentLog: [AlignmentLogEntry]

    public init(version: Int = PersistedState.currentVersion,
                settings: Settings = .default,
                session: SessionState = .idle,
                log: [CompletedSession] = [],
                sessionLog: [SessionLogEntry] = [],
                keptIdeas: [KeptIdea] = [],
                mcpAudit: [MCPExchange] = [],
                alignmentLog: [AlignmentLogEntry] = []) {
        self.version = version
        self.settings = settings
        self.session = session
        self.log = log
        self.sessionLog = sessionLog
        self.keptIdeas = keptIdeas
        self.mcpAudit = mcpAudit
        self.alignmentLog = alignmentLog
    }

    public static let initial = PersistedState()

    // Tolerant decoding: a *missing* top-level field defaults instead of failing
    // the whole load, so adding a new section never wipes a user's history. A
    // *malformed* field still throws — caught by StateStore, which backs up the
    // file rather than discarding it.
    private enum CodingKeys: String, CodingKey {
        case version, settings, session, log, sessionLog, keptIdeas, mcpAudit, alignmentLog
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? .default
        self.session = try c.decodeIfPresent(SessionState.self, forKey: .session) ?? .idle
        self.log = try c.decodeIfPresent([CompletedSession].self, forKey: .log) ?? []
        self.sessionLog = try c.decodeIfPresent([SessionLogEntry].self, forKey: .sessionLog) ?? []
        self.keptIdeas = try c.decodeIfPresent([KeptIdea].self, forKey: .keptIdeas) ?? []
        self.mcpAudit = try c.decodeIfPresent([MCPExchange].self, forKey: .mcpAudit) ?? []
        self.alignmentLog = try c.decodeIfPresent([AlignmentLogEntry].self, forKey: .alignmentLog) ?? []
    }
}

/// The headless brain. No UI, no system APIs — pure, deterministic, testable.
public final class SessionEngine {
    /// The one-breath gray pause (ADR-0017): a FIXED ~8s, never a user-tuned dial.
    /// Canonical here so a stale stored `settings.frictionDelay` can't drift it.
    public static let oneBreath: TimeInterval = 8

    public private(set) var session: SessionState
    public var settings: Settings
    public private(set) var log: [CompletedSession]
    /// The private replay log (Rung 4). Append-only; rides the snapshot to disk.
    public private(set) var sessionLog: [SessionLogEntry]
    /// The kept-ideas store (MCP-GATE Phase 0). Mutated only through `keep`/`ingest`/
    /// `resolveKept`/`graduateKept`/`pruneResolved`; rides the snapshot to disk.
    public private(set) var keptIdeas: [KeptIdea]
    /// The MCP audit log (MCP-GATE Phase 0). Append-only via `logMCPExchange` (rolling-capped).
    public private(set) var mcpAudit: [MCPExchange]
    /// The private alignment replay log (MCP-GATE Phase 3). Append-only via `logAlignment`
    /// (rolling-capped); `recordAlignmentChoice` stamps the user's now/later ground truth.
    public private(set) var alignmentLog: [AlignmentLogEntry]

    private let clock: Clock
    private let parser: IntentParser

    public init(persisted: PersistedState = .initial,
                clock: Clock = SystemClock(),
                parser: IntentParser = RuleBasedIntentParser()) {
        self.settings = persisted.settings
        self.session = persisted.session
        self.log = persisted.log
        self.sessionLog = persisted.sessionLog
        self.keptIdeas = persisted.keptIdeas
        self.mcpAudit = persisted.mcpAudit
        self.alignmentLog = persisted.alignmentLog
        self.clock = clock
        self.parser = parser
    }

    public func snapshot() -> PersistedState {
        PersistedState(settings: settings, session: session, log: log, sessionLog: sessionLog,
                       keptIdeas: keptIdeas, mcpAudit: mcpAudit, alignmentLog: alignmentLog)
    }

    /// Record one shaped session start in the private replay log (Rung 4). Stamps
    /// `when`/`tod` from the engine clock so the log's time line matches the rest of
    /// the state. Called at the same point `learn()` fires.
    public func logSessionStart(rawUtterance: String, summary: String, kind: IntentKind,
                                source: LaneSource, confidence: Confidence,
                                predicted: [Target], confirmed: [Target]) {
        let now = clock.now
        sessionLog.append(SessionLogEntry(
            when: now, tod: TimeOfDay.from(now), rawUtterance: rawUtterance, summary: summary, kind: kind,
            source: source, confidence: confidence, predicted: predicted, confirmed: confirmed))
    }

    // MARK: - Actions

    /// Begin a focus session for a freshly typed intent.
    @discardableResult
    public func setIntent(_ text: String, durationOverride: TimeInterval? = nil) -> SessionState {
        var intent = parser.parse(text)
        if let override = durationOverride { intent.plannedDuration = override }
        return setIntent(intent, plan: parser.basePlan(for: intent))
    }

    /// Pure overload: begin a session from an already-built intent + plan (e.g.
    /// from the hybrid LLM parser) without re-parsing text. The plan is still
    /// finalized against the user's safelist/kryptonite.
    @discardableResult
    public func setIntent(_ intent: Intent, plan: Plan) -> SessionState {
        var intent = intent
        if intent.plannedDuration == nil, intent.kind == .freePlay {
            intent.plannedDuration = settings.defaultFreePlay
        }
        let start = clock.now
        session = SessionState(
            phase: .focusing,
            intent: intent,
            plan: finalize(plan),
            startedAt: start,
            deadline: intent.plannedDuration.map { start.addingTimeInterval($0) },
            taperIndex: 0,
            detours: 0,
            breakEndsAt: nil
        )
        return session
    }

    /// Re-evaluate time-based transitions (focusing -> expired, break -> idle).
    /// Called whenever we want "now" reflected in the state.
    public func refresh() {
        switch session.phase {
        case .focusing:
            if let deadline = session.deadline, clock.now >= deadline {
                session.phase = .expired
            }
        case .onBreak:
            if let ends = session.breakEndsAt, clock.now >= ends {
                session.phase = .idle
                session.breakEndsAt = nil
            }
        default:
            break
        }
    }

    /// Resolve a target to exactly one of three deterministic zones (ADR-0017) — no
    /// user-tuned intensity dial. Membership decides; the user only curates the lists.
    ///   • WALL (black): the "block list" (`kryptonite`) → `.block`. Checked FIRST, and
    ///     ALWAYS — even with no session and in companion mode (ADR-0019): the block list
    ///     is a STANDING wall, not a session-scoped one. The things you've decided don't
    ///     belong here, full stop. Wins over any lane/safelist; escapable only by ⌃⌥⌘-Esc
    ///     (or ending a session) — never the 🎟️ break (the break frees only the gray zone).
    ///   • OPEN (white): safelist (always-allowed essentials) ∪ the session's open lane.
    ///   • ONE-BREATH (gray): everything else off-lane → a single short pause
    ///     (`frictionDelay`, ~8s ≈ one breath), then it opens. Behavior, not a setting.
    ///     Session-scoped: with no intent set, off-lane apps flow freely (only the wall holds).
    public func decide(_ target: Target) -> AccessDecision {
        // The block list ("kryptonite") is a STANDING wall — it does not require an active
        // session, so it holds even idle / in companion mode (ADR-0019, amends ADR-0017's
        // "for the whole session" framing for this list only). Checked before the phase
        // guard so it bites everywhere; per-session "not this session" holds stay below it.
        if TargetMatcher.matches(target, anyOf: settings.kryptonite) { return .block }
        guard session.phase == .focusing || session.phase == .expired else { return .open }
        // Per-session "not this session" holds (only exist mid-session).
        if let plan = session.plan, TargetMatcher.matches(target, anyOf: plan.blocked) { return .block }
        // The open lane.
        if TargetMatcher.matches(target, anyOf: settings.safelist) { return .open }
        if let plan = session.plan, TargetMatcher.matches(target, anyOf: plan.openFreely) { return .open }
        // Off-lane, but not blocked: one breath (fixed ~8s, not the legacy stored
        // frictionDelay), then it opens on its own.
        return .wait(Self.oneBreath)
    }

    public func recordDetour() {
        session.detours += 1
    }

    /// Count an app activation toward "most used" (for the shaping picker).
    public func bumpUsage(_ bundleID: String) {
        settings.appUsage[bundleID, default: 0] += 1
    }

    /// Replace the learned correction for an intent kind with the user's latest picks.
    public func setLearned(key: String, allow: [Target], block: [Target]) {
        settings.learned.removeAll { $0.key == key }
        guard !allow.isEmpty || !block.isEmpty else { return }
        settings.learned.append(LearnedMapping(key: key, allow: allow, block: block))
    }

    /// Open a target for the rest of this session (and optionally remember it forever).
    public func allow(_ target: Target, remember: Bool = false) {
        guard var plan = session.plan else { return }
        plan.waits.removeAll { TargetMatcher.matches($0, target) }
        plan.blocked.removeAll { TargetMatcher.matches($0, target) }   // allowing lifts a "not this session" hold
        if !TargetMatcher.matches(target, anyOf: plan.openFreely) { plan.openFreely.append(target) }
        session.plan = plan
        if remember, !TargetMatcher.matches(target, anyOf: settings.safelist) {
            settings.safelist.append(target)
        }
    }

    /// The interstitial's "add to this session" — allow, just for now.
    public func addToSession(_ target: Target) { allow(target, remember: false) }

    /// Hold a target for the rest of this session — the "not this session" card.
    /// The inverse of `allow`; a later `allow` lifts it. (Per-app "never, for me"
    /// is the kryptonite list in Settings, not this.)
    public func blockForSession(_ target: Target) {
        guard var plan = session.plan else { return }
        plan.openFreely.removeAll { TargetMatcher.matches($0, target) }
        plan.waits.removeAll { TargetMatcher.matches($0, target) }
        if !TargetMatcher.matches(target, anyOf: plan.blocked) { plan.blocked.append(target) }
        session.plan = plan
    }

    /// Move a target back behind friction for this session (and drop it from always-allowed).
    public func disallow(_ target: Target) {
        guard var plan = session.plan else { return }
        plan.openFreely.removeAll { TargetMatcher.matches($0, target) }
        if !TargetMatcher.matches(target, anyOf: plan.waits) { plan.waits.append(target) }
        session.plan = plan
        settings.safelist.removeAll { TargetMatcher.matches($0, target) }
    }

    /// Buy more time. Mid-session ("more time" on the focus screen) just pushes the
    /// deadline out by the first taper step, leaving the post-expiry taper untouched —
    /// but only for a timeboxed session; an open-ended one has no deadline to extend
    /// (and we must never silently *give* it one, which would start a countdown).
    /// Once expired, this drives the diminishing taper (5 -> 2 -> 1); when it's spent
    /// we lock gently and record the session. Returns false only when the taper's done.
    @discardableResult
    public func extend() -> Bool {
        if session.phase == .focusing {
            guard let deadline = session.deadline else { return false }   // open-ended → nothing to extend
            session.deadline = deadline.addingTimeInterval(settings.taperSteps.first ?? 300)
            return true
        }
        guard session.phase == .expired else { return false }
        if session.taperIndex < settings.taperSteps.count {
            let add = settings.taperSteps[session.taperIndex]
            session.taperIndex += 1
            session.deadline = (session.deadline ?? clock.now).addingTimeInterval(add)
            session.phase = .focusing
            return true
        }
        finalizeSession()      // gentle lock
        return false
    }

    /// The big "done" button. Records the session and returns it for the celebration.
    @discardableResult
    public func finish() -> CompletedSession? {
        guard session.phase == .focusing || session.phase == .expired else { return nil }
        return finalizeSession()
    }

    /// Stop the session without recording it — the intent wasn't achieved, so it's
    /// neither celebrated nor logged (no shame, no false "you did it").
    public func cancel() {
        guard session.phase == .focusing || session.phase == .expired else { return }
        session = .idle
    }

    public func takeBreak() {
        session.phase = .onBreak
        session.breakEndsAt = clock.now.addingTimeInterval(settings.breakLength)
    }

    public func endBreak() {
        session.phase = .idle
        session.breakEndsAt = nil
    }

    public func consistency() -> Consistency {
        ConsistencyCalculator.compute(log: log, now: clock.now)
    }

    // MARK: - Kept ideas (MCP-GATE Phase 0: park the good)
    //
    // The additive half of the AI surface: catch an off-intent idea instead of blocking
    // it, and reliably return it at a seam. An idea never auto-leaves `.kept`; only an
    // explicit triage act resolves it (capture you can trust — brain_fry §5).

    /// Catch an idea for later (the island's "later", or a manual capture). Stamps
    /// `capturedAt` from the engine clock and denormalizes the live intent so the idea
    /// remembers what it was kept FROM. MCP-GATE §4.4 path 1.
    @discardableResult
    public func keep(summary: String, capturedPrompt: String = "", source: KeptSource = .spawnFork) -> KeptIdea {
        let idea = KeptIdea(summary: summary, capturedPrompt: capturedPrompt, capturedAt: clock.now,
                            keptFromIntent: session.intent?.summary ?? "",
                            keptFromKind: session.intent?.kind ?? .unknown, source: source)
        keptIdeas.append(idea)
        return idea
    }

    /// Ingest a `park_vector` inbox record (the relay's durable `park_<uuid>.json`).
    /// IDEMPOTENT by id — a re-read or a launch-time reconcile of the same file is a
    /// no-op — and it fills the intent context the relay can't see (Tier 0 keeps the
    /// intent on-device) from the live session. Returns the resulting idea (existing or
    /// new). MCP-GATE §4.4 path 2.
    @discardableResult
    public func ingest(_ inbox: ParkInbox) -> KeptIdea {
        if let existing = keptIdeas.first(where: { $0.id == inbox.id }) { return existing }
        let idea = KeptIdea(id: inbox.id, summary: inbox.summary, capturedPrompt: inbox.capturedPrompt,
                            capturedAt: Date(timeIntervalSince1970: inbox.capturedAt),
                            keptFromIntent: session.intent?.summary ?? "",
                            keptFromKind: session.intent?.kind ?? .unknown, source: inbox.source)
        keptIdeas.append(idea)
        return idea
    }

    /// Still-waiting ideas (the only non-terminal status), newest first.
    public func openKept() -> [KeptIdea] {
        keptIdeas.filter { $0.status == .kept }.sorted { $0.capturedAt > $1.capturedAt }
    }

    /// Still-waiting ideas kept on/after `date` — the session-end seam ("what you kept
    /// this session", passing the session's `startedAt`).
    public func keptSince(_ date: Date) -> [KeptIdea] {
        openKept().filter { $0.capturedAt >= date }
    }

    /// Still-waiting ideas kept today (the engine clock's calendar day) — the end-of-day
    /// review seam.
    public func keptToday(calendar: Calendar = .current) -> [KeptIdea] {
        keptSince(calendar.startOfDay(for: clock.now))
    }

    /// Still-waiting ideas kept FROM an intent matching `summary` — the next-start recall
    /// seam. Matches on Sørensen–Dice ≥ τ (reusing the ADR-0010 matcher); a normalized-
    /// exact match scores 1.0, so "ship v1" recalls ideas kept from "ship v1 to 3 people".
    public func keptFrom(intentSummary summary: String) -> [KeptIdea] {
        let tokens = LearnedMapping.normalizedTokens(summary)
        guard !tokens.isEmpty else { return [] }
        return openKept().filter { idea in
            let other = LearnedMapping.normalizedTokens(idea.keptFromIntent)
            guard !other.isEmpty else { return false }
            return LearnedLookup.diceCoefficient(tokens, other) >= LearnedLookup.fuzzyThreshold
        }
    }

    /// Resolve a kept idea to a terminal status (the triage ritual) — stamps `resolvedAt`
    /// from the clock and an optional hand-off note (the scope guardrail: capture +
    /// triage, then hand off). Only a still-`.kept` idea can be resolved; a no-op
    /// otherwise. Returns the updated idea.
    @discardableResult
    public func resolveKept(id: UUID, to status: KeptStatus, note: String? = nil) -> KeptIdea? {
        guard status.isResolved,
              let i = keptIdeas.firstIndex(where: { $0.id == id }), keptIdeas[i].status == .kept
        else { return nil }
        keptIdeas[i].status = status
        keptIdeas[i].resolvedAt = clock.now
        if let note { keptIdeas[i].handoffNote = note }
        return keptIdeas[i]
    }

    /// Graduate a kept idea into a focus intent of its own ("make it today's focus"):
    /// marks it `.graduated` and returns the parsed `Intent`, ready to feed `setIntent`.
    /// Returns nil if there's no such still-kept idea.
    public func graduateKept(id: UUID) -> Intent? {
        guard let idea = keptIdeas.first(where: { $0.id == id }), idea.status == .kept else { return nil }
        let intent = parser.parse(idea.summary)
        resolveKept(id: id, to: .graduated, note: "→ became a focus")
        return intent
    }

    /// Bump the resurface counter for ideas shown at a seam — the anti-guilt-graveyard
    /// governor (the UI foregrounds an idea for an explicit decision at `resurfacedCount`
    /// ≥ 3; it is NEVER auto-dropped). MCP-GATE §3 Phase 2.
    public func markResurfaced(ids: [UUID]) {
        for i in keptIdeas.indices where ids.contains(keptIdeas[i].id) { keptIdeas[i].resurfacedCount += 1 }
    }

    /// Trim resolved history to the most recent `max` (by `resolvedAt`). NEVER removes a
    /// still-`.kept` idea — capture you can trust (brain_fry §5). MCP-GATE §3 Phase 2.
    public func pruneResolved(max: Int = 200) {
        let resolved = keptIdeas.filter { $0.status.isResolved }
        guard resolved.count > max else { return }
        let keepIDs = Set(resolved
            .sorted {
                let l = $0.resolvedAt ?? $0.capturedAt, r = $1.resolvedAt ?? $1.capturedAt
                return l != r ? l > r : $0.id.uuidString > $1.id.uuidString   // stable: Swift's sort isn't
            }
            .prefix(max).map(\.id))
        keptIdeas.removeAll { $0.status.isResolved && !keepIDs.contains($0.id) }
    }

    /// Record one MCP exchange for the "what crossed" inspector, rolling-capped at `max`
    /// (the uncapped append-only NDJSON sidecar is a Phase-5 UI concern). `crossedIntent`
    /// is frozen here so a later privacy toggle never rewrites history. MCP-GATE §5.2.
    public func logMCPExchange(tool: MCPTool, inbound: String, outbound: String,
                               privacy: MCPPrivacy, crossedIntent: Bool, max: Int = 500) {
        mcpAudit.append(MCPExchange(when: clock.now, tool: tool, inbound: inbound,
                                    outbound: outbound, privacy: privacy, crossedIntent: crossedIntent))
        if mcpAudit.count > max { mcpAudit.removeFirst(mcpAudit.count - max) }
    }

    /// Record one judged `check_alignment` in the private replay log (MCP-GATE Phase 3),
    /// rolling-capped. `intentSummary`/`taskSummary` live here only on-device (never sent)
    /// to make the τ-tuning falsifiers measurable.
    public func logAlignment(callId: String = "", intentSummary: String, taskSummary: String,
                             result: AlignmentResult, max: Int = 500) {
        alignmentLog.append(AlignmentLogEntry(
            when: clock.now, callId: callId, intentSummary: intentSummary, taskSummary: taskSummary,
            similarity: result.similarity, source: result.source, verdict: result.verdict,
            confidence: result.confidence))
        if alignmentLog.count > max { alignmentLog.removeFirst(alignmentLog.count - max) }
    }

    /// Stamp the user's now/later choice onto the entry for THIS `callId` — the free
    /// ground-truth label for tuning τ. Targeting by callId (not `.last`) keeps interleaved
    /// judgements and aligned (never-forked) entries from being mislabelled (MCP-GATE M1).
    /// No-ops for an empty/unknown callId (e.g. the debug fork, which has no judgement).
    public func recordAlignmentChoice(_ choice: AlignmentChoice, forCallId callId: String) {
        guard !callId.isEmpty,
              let i = alignmentLog.lastIndex(where: { $0.callId == callId && $0.choice == .none }) else { return }
        alignmentLog[i].choice = choice
    }

    // MARK: - Internals

    @discardableResult
    private func finalizeSession() -> CompletedSession? {
        guard let start = session.startedAt, let intent = session.intent else {
            session = .idle
            return nil
        }
        let minutes = max(0, Int((clock.now.timeIntervalSince(start) / 60).rounded()))
        let done = CompletedSession(endedAt: clock.now,
                                    focusedMinutes: minutes,
                                    intentSummary: intent.summary,
                                    detours: session.detours,
                                    targets: session.plan?.openFreely ?? [])
        log.append(done)
        session = .idle
        return done
    }

    /// Merge the parser's base plan with the user's durable safelist/kryptonite.
    /// Uses `TargetMatcher` (not exact `Equatable`) throughout, so a name-only
    /// safelist entry dedupes against a bundle-id'd plan target and a kryptonite
    /// domain strips its subdomains — matching how `decide()` actually evaluates.
    private func finalize(_ base: Plan) -> Plan {
        var open = base.openFreely
        for t in settings.safelist where !TargetMatcher.matches(t, anyOf: open) { open.append(t) }
        open.removeAll { TargetMatcher.matches($0, anyOf: settings.kryptonite) }   // a set-aside target never opens freely

        // Set-aside targets (kryptonite) live in no plan lane — `decide()` checks the
        // settings list first and walls them directly. We only keep them out of the open +
        // wait lanes so nothing short-circuits them to `.open`. safelist still wins over
        // ordinary waits.
        var waits = base.waits
        waits.removeAll { TargetMatcher.matches($0, anyOf: settings.safelist) }
        waits.removeAll { TargetMatcher.matches($0, anyOf: settings.kryptonite) }

        return Plan(openFreely: open, waits: waits, blocked: base.blocked)
    }
}
