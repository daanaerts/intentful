import Foundation

// MARK: - Targets (an app or a website)

public enum TargetType: String, Codable, Sendable {
    case app
    case site
}

public struct Target: Codable, Equatable, Hashable, Sendable {
    public var type: TargetType
    public var name: String
    public var bundleID: String?   // canonical key for apps; nil for sites / unknown
    public init(type: TargetType, name: String, bundleID: String? = nil) {
        self.type = type
        self.name = name
        self.bundleID = bundleID
    }

    public static func app(bundleID: String, name: String) -> Target {
        Target(type: .app, name: name, bundleID: bundleID)
    }
    public static func site(host: String) -> Target {
        Target(type: .site, name: TargetMatcher.normalizedHost(host))
    }
}

// MARK: - Intent

public enum IntentKind: String, Codable, Sendable, CaseIterable {
    case deepWork
    case communication
    case learning
    case admin
    case freePlay
    case unknown
}

/// What the user typed at the gate, parsed into something the engine can act on.
/// (The rule-based parser fills this in today; the on-device LLM will later.)
public struct Intent: Codable, Equatable, Sendable {
    public var rawText: String
    public var summary: String
    public var kind: IntentKind
    public var plannedDuration: TimeInterval?   // nil == open-ended
    public init(rawText: String, summary: String, kind: IntentKind, plannedDuration: TimeInterval?) {
        self.rawText = rawText
        self.summary = summary
        self.kind = kind
        self.plannedDuration = plannedDuration
    }
}

/// The session lane: what flows freely, what waits, and what's held.
public struct Plan: Codable, Equatable, Sendable {
    public var openFreely: [Target]
    public var waits: [Target]
    public var blocked: [Target]   // "not this session" — held hard, never auto-releases
    public init(openFreely: [Target], waits: [Target], blocked: [Target] = []) {
        self.openFreely = openFreely
        self.waits = waits
        self.blocked = blocked
    }

    // Tolerant decode: a plan persisted before `blocked` existed reads as [] rather
    // than failing the load — the loss-resistant pattern used across PersistedState/Settings.
    private enum CodingKeys: String, CodingKey { case openFreely, waits, blocked }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        openFreely = try c.decodeIfPresent([Target].self, forKey: .openFreely) ?? []
        waits = try c.decodeIfPresent([Target].self, forKey: .waits) ?? []
        blocked = try c.decodeIfPresent([Target].self, forKey: .blocked) ?? []
    }
}

// MARK: - Settings

/// How present intentful is. `companion` runs alongside your mac (today's build);
/// `gate` is the doorway you pass through on startup. 🚧 gate is not enforced yet
/// (needs the login-item / OS tier) — the setting is stored, not acted on.
public enum OperatingMode: String, Codable, Sendable, CaseIterable { case companion, gate }

/// DEAD since ADR-0017 — access is now three deterministic zones (open · one-breath ·
/// wall), not a user-tuned dial. Kept only so old saved settings tolerant-decode; never
/// read by `decide()` or shown in the UI. Do not wire new behaviour to it.
public enum EnforcementIntensity: String, Codable, Sendable, CaseIterable { case gentle, friction, hard }

/// What to do with off-lane apps already open when a session starts.
public enum ClearOnStart: String, Codable, Sendable, CaseIterable { case ask, suspend, quit, nothing }

public struct Settings: Codable, Equatable, Sendable {
    public var safelist: [Target]        // "always allowed" — joins every session (ADR-0017 white)
    public var kryptonite: [Target]      // the "block list" — the session-long wall (ADR-0017 black)
    public var frictionDelay: TimeInterval   // LEGACY since ADR-0017 (friction is fixed, not a dial); the gray pause is now SessionEngine.oneBreath. Kept for tolerant-decode
    public var kryptoniteDelay: TimeInterval // DEAD since ADR-0017 (set-aside is a wall, not a pause); kept for tolerant-decode
    public var defaultFreePlay: TimeInterval
    public var breakLength: TimeInterval
    public var taperSteps: [TimeInterval] // diminishing extensions, e.g. 5m, 2m, 1m
    public var learned: [LearnedMapping]  // per-intent corrections the user has taught us
    public var appUsage: [String: Int]    // bundleID -> activation count, for "most used"
    public var favourites: [Favourite]    // the cultivated home-shelf "main moves"
    public var operatingMode: OperatingMode
    public var enforcementIntensity: EnforcementIntensity
    public var clearOnStart: ClearOnStart
    public var mcpPrivacy: MCPPrivacy    // how much the MCP tools may RETURN to Claude (MCP-GATE §5.1); default on-device-only

    public init(safelist: [Target] = Settings.defaultSafelist,
                kryptonite: [Target] = [],
                frictionDelay: TimeInterval = 8,
                kryptoniteDelay: TimeInterval = 90,
                defaultFreePlay: TimeInterval = 15 * 60,
                breakLength: TimeInterval = 15 * 60,
                taperSteps: [TimeInterval] = [5 * 60, 2 * 60, 1 * 60],
                learned: [LearnedMapping] = [],
                appUsage: [String: Int] = [:],
                favourites: [Favourite] = [],
                operatingMode: OperatingMode = .companion,
                enforcementIntensity: EnforcementIntensity = .friction,
                clearOnStart: ClearOnStart = .ask,
                mcpPrivacy: MCPPrivacy = .onDeviceOnly) {
        self.safelist = safelist
        self.kryptonite = kryptonite
        self.frictionDelay = frictionDelay
        self.kryptoniteDelay = kryptoniteDelay
        self.defaultFreePlay = defaultFreePlay
        self.breakLength = breakLength
        self.taperSteps = taperSteps
        self.learned = learned
        self.appUsage = appUsage
        self.favourites = favourites
        self.operatingMode = operatingMode
        self.enforcementIntensity = enforcementIntensity
        self.clearOnStart = clearOnStart
        self.mcpPrivacy = mcpPrivacy
    }

    // Tolerant decode: a missing field defaults instead of failing the load, so
    // these new sections never wipe a returning user's saved settings.
    // `suspendList` (an old standing tier, removed in ADR-0017) is intentionally absent:
    // any such key in an old state.json is simply ignored on decode — loss-resistant.
    private enum CodingKeys: String, CodingKey {
        case safelist, kryptonite, frictionDelay, kryptoniteDelay,
             defaultFreePlay, breakLength, taperSteps, learned, appUsage, favourites,
             operatingMode, enforcementIntensity, clearOnStart, mcpPrivacy
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        safelist = try c.decodeIfPresent([Target].self, forKey: .safelist) ?? Settings.defaultSafelist
        kryptonite = try c.decodeIfPresent([Target].self, forKey: .kryptonite) ?? []
        frictionDelay = try c.decodeIfPresent(TimeInterval.self, forKey: .frictionDelay) ?? 8
        kryptoniteDelay = try c.decodeIfPresent(TimeInterval.self, forKey: .kryptoniteDelay) ?? 90
        defaultFreePlay = try c.decodeIfPresent(TimeInterval.self, forKey: .defaultFreePlay) ?? 15 * 60
        breakLength = try c.decodeIfPresent(TimeInterval.self, forKey: .breakLength) ?? 15 * 60
        taperSteps = try c.decodeIfPresent([TimeInterval].self, forKey: .taperSteps) ?? [5 * 60.0, 2 * 60.0, 1 * 60.0]
        learned = try c.decodeIfPresent([LearnedMapping].self, forKey: .learned) ?? []
        appUsage = try c.decodeIfPresent([String: Int].self, forKey: .appUsage) ?? [:]
        favourites = try c.decodeIfPresent([Favourite].self, forKey: .favourites) ?? []
        operatingMode = try c.decodeIfPresent(OperatingMode.self, forKey: .operatingMode) ?? .companion
        enforcementIntensity = try c.decodeIfPresent(EnforcementIntensity.self, forKey: .enforcementIntensity) ?? .friction
        clearOnStart = try c.decodeIfPresent(ClearOnStart.self, forKey: .clearOnStart) ?? .ask
        mcpPrivacy = (try? c.decode(MCPPrivacy.self, forKey: .mcpPrivacy)) ?? .onDeviceOnly
    }

    public static let defaultSafelist: [Target] = [
        Target(type: .app, name: "1Password"),
        Target(type: .app, name: "System Settings"),
        Target(type: .app, name: "Messages"),
        Target(type: .app, name: "Phone"),
        Target(type: .app, name: "intentful"),
    ]

    public static let `default` = Settings()
}

/// A cultivated "main move" the user pins to the home shelf — a persistent
/// starting position (e.g. "catch up on inbox" with Mail + Calendar). Tapping one
/// starts a session straight into its lane, skipping the shaping screen. The glyph
/// is a user-picked emoji; `targets` carry their real bundle ids (icons + matching).
public struct Favourite: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var glyph: String          // a picked emoji, e.g. "📥"
    public var name: String           // the shown intent name, e.g. "catch up on inbox"
    public var intentText: String     // what we feed the gate (may equal name, may add a duration)
    public var targets: [Target]      // member apps + sites (mixed, like Plan.openFreely)

    public init(id: UUID = UUID(), glyph: String, name: String, intentText: String? = nil, targets: [Target] = []) {
        self.id = id
        self.glyph = glyph
        self.name = name
        self.intentText = intentText ?? name
        self.targets = targets
    }

    // Tolerant decode — same loss-resistant pattern as the rest of the store.
    private enum CodingKeys: String, CodingKey { case id, glyph, name, intentText, targets }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        glyph = try c.decodeIfPresent(String.self, forKey: .glyph) ?? "⭑"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        intentText = try c.decodeIfPresent(String.self, forKey: .intentText) ?? name
        targets = try c.decodeIfPresent([Target].self, forKey: .targets) ?? []
    }
}

/// A correction the user has taught us for a given kind of intent
/// (e.g. "for deepWork, always allow Figma"). Rides the StateStore JSON.
public struct LearnedMapping: Codable, Equatable, Sendable {
    public var key: String          // today: IntentKind.rawValue
    public var allow: [Target]
    public var block: [Target]
    public init(key: String, allow: [Target] = [], block: [Target] = []) {
        self.key = key
        self.allow = allow
        self.block = block
    }
}

// MARK: - Session state

public enum SessionPhase: String, Codable, Sendable, Equatable {
    case idle        // the gate / locked, awaiting an intent
    case focusing    // an intent is active
    case expired     // timebox elapsed, offering the taper
    case onBreak     // a managed "take 15"
}

public struct SessionState: Codable, Equatable, Sendable {
    public var phase: SessionPhase
    public var intent: Intent?
    public var plan: Plan?
    public var startedAt: Date?
    public var deadline: Date?
    public var taperIndex: Int
    public var detours: Int
    public var breakEndsAt: Date?

    public init(phase: SessionPhase,
                intent: Intent? = nil,
                plan: Plan? = nil,
                startedAt: Date? = nil,
                deadline: Date? = nil,
                taperIndex: Int = 0,
                detours: Int = 0,
                breakEndsAt: Date? = nil) {
        self.phase = phase
        self.intent = intent
        self.plan = plan
        self.startedAt = startedAt
        self.deadline = deadline
        self.taperIndex = taperIndex
        self.detours = detours
        self.breakEndsAt = breakEndsAt
    }

    public static let idle = SessionState(phase: .idle)
}

/// Recorded when a focus session ends — the raw material for consistency stats,
/// and the lane it ran with, so "pick up where you left off" can show its apps.
public struct CompletedSession: Codable, Equatable, Sendable {
    public var endedAt: Date
    public var focusedMinutes: Int
    public var intentSummary: String
    public var detours: Int
    public var targets: [Target]   // the lane (apps + sites) this session ran with
    public init(endedAt: Date, focusedMinutes: Int, intentSummary: String, detours: Int, targets: [Target] = []) {
        self.endedAt = endedAt
        self.focusedMinutes = focusedMinutes
        self.intentSummary = intentSummary
        self.detours = detours
        self.targets = targets
    }

    // Tolerant decode: logs written before `targets` existed read as [] rather than
    // failing the whole load — the loss-resistant pattern used across the store.
    private enum CodingKeys: String, CodingKey { case endedAt, focusedMinutes, intentSummary, detours, targets }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        endedAt = try c.decode(Date.self, forKey: .endedAt)
        focusedMinutes = try c.decodeIfPresent(Int.self, forKey: .focusedMinutes) ?? 0
        intentSummary = try c.decodeIfPresent(String.self, forKey: .intentSummary) ?? ""
        detours = try c.decodeIfPresent(Int.self, forKey: .detours) ?? 0
        targets = try c.decodeIfPresent([Target].self, forKey: .targets) ?? []
    }
}

/// Consistency-over-perfection metrics. Deliberately no "current streak" that a
/// single off-day can reset to zero.
public struct Consistency: Codable, Equatable, Sendable {
    public var reclaimedThisWeekMinutes: Int
    public var focusedDaysLast7: Int
    public var bestWeekMinutes: Int
    public var totalSessions: Int
    public var totalFocusedMinutes: Int
    public init(reclaimedThisWeekMinutes: Int, focusedDaysLast7: Int, bestWeekMinutes: Int, totalSessions: Int, totalFocusedMinutes: Int) {
        self.reclaimedThisWeekMinutes = reclaimedThisWeekMinutes
        self.focusedDaysLast7 = focusedDaysLast7
        self.bestWeekMinutes = bestWeekMinutes
        self.totalSessions = totalSessions
        self.totalFocusedMinutes = totalFocusedMinutes
    }
}

/// What should happen when the user reaches for a target right now (ADR-0017).
public enum AccessDecision: Equatable, Sendable {
    case open
    case wait(TimeInterval)   // gray one-breath: a short warm pause, then it opens on its own
    case block                // the wall: "block list" / "not this session" — held until session end or ⌃⌥⌘-Esc (NOT the 🎟️ break)
}
