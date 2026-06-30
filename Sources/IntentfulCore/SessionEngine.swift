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

    public init(version: Int = PersistedState.currentVersion,
                settings: Settings = .default,
                session: SessionState = .idle,
                log: [CompletedSession] = []) {
        self.version = version
        self.settings = settings
        self.session = session
        self.log = log
    }

    public static let initial = PersistedState()

    // Tolerant decoding: a *missing* top-level field defaults instead of failing
    // the whole load, so adding a new section never wipes a user's history. A
    // *malformed* field still throws — caught by StateStore, which backs up the
    // file rather than discarding it.
    private enum CodingKeys: String, CodingKey { case version, settings, session, log }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? .default
        self.session = try c.decodeIfPresent(SessionState.self, forKey: .session) ?? .idle
        self.log = try c.decodeIfPresent([CompletedSession].self, forKey: .log) ?? []
    }
}

/// The headless brain. No UI, no system APIs — pure, deterministic, testable.
public final class SessionEngine {
    public private(set) var session: SessionState
    public var settings: Settings
    public private(set) var log: [CompletedSession]

    private let clock: Clock
    private let parser: IntentParser

    public init(persisted: PersistedState = .initial,
                clock: Clock = SystemClock(),
                parser: IntentParser = RuleBasedIntentParser()) {
        self.settings = persisted.settings
        self.session = persisted.session
        self.log = persisted.log
        self.clock = clock
        self.parser = parser
    }

    public func snapshot() -> PersistedState {
        PersistedState(settings: settings, session: session, log: log)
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

    /// Would this target open immediately, get the friction pause, or be held?
    public func decide(_ target: Target) -> AccessDecision {
        guard session.phase == .focusing || session.phase == .expired else { return .open }
        // Your standing rabbit-holes get the STRONG warm pause (escapable by waiting it
        // out / the 🎟️ ticket), never a wall — the science default (SCIENCE §03, ADR-0005).
        // It still wins over the lane + safelist, so a rabbit-hole is always slowed down.
        if TargetMatcher.matches(target, anyOf: settings.kryptonite) { return .wait(settings.kryptoniteDelay) }
        if let plan = session.plan, TargetMatcher.matches(target, anyOf: plan.blocked) { return .block }  // "not this session"
        // Then the open lane.
        if TargetMatcher.matches(target, anyOf: settings.safelist) { return .open }
        if let plan = session.plan, TargetMatcher.matches(target, anyOf: plan.openFreely) { return .open }
        // Off-lane: how present enforcement is decides a warm pause vs. a clean block.
        switch settings.enforcementIntensity {
        case .hard:              return .block
        case .friction, .gentle: return .wait(settings.frictionDelay)   // gentle not yet differentiated
        }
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

    /// Take the next diminishing extension (5 -> 2 -> 1). Returns false when the
    /// taper is exhausted, at which point we lock gently and record the session.
    @discardableResult
    public func extend() -> Bool {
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
        open.removeAll { TargetMatcher.matches($0, anyOf: settings.kryptonite) }   // a rabbit-hole never opens freely

        // Rabbit-holes (kryptonite) live in no plan lane — `decide()` checks the settings
        // list first and gives them the strong pause directly. We only keep them out of the
        // open + wait lanes so nothing short-circuits them to `.open`. safelist still wins
        // over ordinary waits.
        var waits = base.waits
        waits.removeAll { TargetMatcher.matches($0, anyOf: settings.safelist) }
        waits.removeAll { TargetMatcher.matches($0, anyOf: settings.kryptonite) }

        return Plan(openFreely: open, waits: waits, blocked: base.blocked)
    }
}
