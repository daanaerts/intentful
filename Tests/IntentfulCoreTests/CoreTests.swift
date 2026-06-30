import Testing
import Foundation
@testable import IntentfulCore

@Suite("intent parsing")
struct ParsingTests {
    let parser = RuleBasedIntentParser()

    @Test("extracts minutes and a clean summary")
    func minutes() {
        let i = parser.parse("write the Q3 memo for 45 min")
        #expect(i.plannedDuration == TimeInterval(45 * 60))
        #expect(i.summary == "write the Q3 memo")
        #expect(i.kind == .deepWork)
    }

    @Test("compact forms: 90m, 1 hour, bare number")
    func compact() {
        #expect(parser.parse("design jam 90m").plannedDuration == TimeInterval(90 * 60))
        #expect(parser.parse("read for 1 hour").plannedDuration == TimeInterval(3600))
        #expect(parser.parse("emails 30").plannedDuration == TimeInterval(30 * 60))
    }

    @Test("does not read 'Q3' as 3 minutes")
    func noFalseDuration() {
        #expect(parser.parse("review the Q3 memo").plannedDuration == nil)
    }

    @Test("classifies free play, comms, deep work")
    func kinds() {
        #expect(parser.parse("chill on social for 30").kind == .freePlay)
        #expect(parser.parse("inbox zero").kind == .communication)
        #expect(parser.parse("build feature x").kind == .deepWork)
    }
}

@Suite("session + taper")
struct SessionTests {
    func makeEngine() -> (SessionEngine, ManualClock) {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        let engine = SessionEngine(persisted: .initial, clock: clock, parser: RuleBasedIntentParser())
        return (engine, clock)
    }

    @Test("focusing then expired once the deadline passes")
    func expiry() {
        let (engine, clock) = makeEngine()
        engine.setIntent("write memo for 45m")
        #expect(engine.session.phase == .focusing)
        clock.advance(minutes: 44); engine.refresh()
        #expect(engine.session.phase == .focusing)
        clock.advance(minutes: 2); engine.refresh()
        #expect(engine.session.phase == .expired)
    }

    @Test("taper gives 5/2/1 then locks gently and records the session")
    func taper() {
        let (engine, clock) = makeEngine()
        engine.setIntent("write memo for 10m")
        clock.advance(minutes: 10); engine.refresh()
        #expect(engine.session.phase == .expired)

        #expect(engine.extend() == true)            // +5
        #expect(engine.session.phase == .focusing)
        clock.advance(minutes: 5); engine.refresh()
        #expect(engine.extend() == true)            // +2
        clock.advance(minutes: 2); engine.refresh()
        #expect(engine.extend() == true)            // +1
        clock.advance(minutes: 1); engine.refresh()

        #expect(engine.extend() == false)           // exhausted
        #expect(engine.session.phase == .idle)
        #expect(engine.log.count == 1)
    }

    @Test("matching targets open, everything else waits")
    func decide() {
        let (engine, _) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(Target(type: .site, name: "github.com")) == .open)
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(30))
    }

    @Test("a rabbit-hole gets the strong warm pause (not a wall), even when the intent would allow it")
    func kryptonite() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        settings.kryptonite = [Target(type: .site, name: "github.com")]
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        // strong pause = the rabbit-hole delay (90s), escapable by waiting it out / 🎟️ — never .block
        #expect(engine.decide(Target(type: .site, name: "github.com")) == .wait(settings.kryptoniteDelay))
    }

    @Test("finish records focused minutes")
    func finish() {
        let (engine, clock) = makeEngine()
        engine.setIntent("deep work for 60m")
        clock.advance(minutes: 47)
        let done = engine.finish()
        #expect(done?.focusedMinutes == 47)
        #expect(engine.session.phase == .idle)
        #expect(engine.consistency().totalFocusedMinutes == 47)
    }
}

@Suite("matching + live lists")
struct MatchingTests {
    func makeEngine() -> (SessionEngine, ManualClock) {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        return (SessionEngine(persisted: .initial, clock: clock, parser: RuleBasedIntentParser()), clock)
    }

    @Test("a site entry matches subdomains and ignores www/scheme/path")
    func siteMatch() {
        let entry = Target(type: .site, name: "youtube.com")
        #expect(TargetMatcher.matches(Target(type: .site, name: "m.youtube.com"), entry))
        #expect(TargetMatcher.matches(Target.site(host: "https://www.youtube.com/watch?v=x"), entry))
        #expect(!TargetMatcher.matches(Target(type: .site, name: "notyoutube.com"), entry))
    }

    @Test("apps match by bundle id, not display name")
    func appMatch() {
        let entry = Target.app(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        #expect(TargetMatcher.matches(Target.app(bundleID: "com.apple.dt.Xcode", name: "Xcode 16.2"), entry))
        #expect(!TargetMatcher.matches(Target.app(bundleID: "com.other.thing", name: "Xcode"), entry))
    }

    @Test("allow opens (incl. subdomains), disallow re-frictions")
    func allowDisallow() {
        let (engine, _) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(30))
        engine.allow(Target(type: .site, name: "youtube.com"))
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .open)
        engine.disallow(Target(type: .site, name: "youtube.com"))
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(30))
    }

    @Test("a rabbit-hole's strong pause wins over the safelist")
    func kryptoniteWins() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        let gh = Target(type: .site, name: "github.com")
        settings.kryptonite = [gh]
        settings.safelist.append(gh)
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(gh) == .wait(settings.kryptoniteDelay))   // slowed, even though it's also safelisted
    }

    @Test("hard intensity holds everything off-lane (the lane still opens)")
    func hardIntensityBlocks() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        settings.enforcementIntensity = .hard
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .block)   // off-lane → held, not paused
        #expect(engine.decide(Target(type: .site, name: "github.com")) == .open)     // the lane still opens
    }

    @Test("blockForSession holds a target (incl. subdomains); allow lifts it")
    func notThisSession() {
        let (engine, _) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        let yt = Target(type: .site, name: "youtube.com")
        #expect(engine.decide(yt) == .wait(30))     // ordinary off-lane → a warm pause
        engine.blockForSession(yt)
        #expect(engine.decide(yt) == .block)         // now held
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .block)
        engine.allow(yt)
        #expect(engine.decide(yt) == .open)          // allow lifts the hold and opens
    }

    @Test("a rabbit-hole stays out of every plan lane — decide() owns the strong pause")
    func kryptoniteFinalizesToNoLane() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        let yt = Target(type: .site, name: "youtube.com")
        settings.kryptonite = [yt]
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        let plan = engine.session.plan
        #expect(plan?.blocked.contains { TargetMatcher.matches($0, yt) } == false)   // not a wall
        #expect(plan?.openFreely.contains { TargetMatcher.matches($0, yt) } == false) // never opens
        #expect(plan?.waits.contains { TargetMatcher.matches($0, yt) } == false)      // the settings check, not a lane
    }

    @Test("suspendList is a start-time hide, not an access gate — decide() ignores it")
    func suspendDoesNotGate() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        let slack = Target.app(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
        settings.suspendList = [slack]
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        // off-lane → the ordinary friction pause, exactly as if it weren't on any list.
        #expect(engine.decide(slack) == .wait(settings.frictionDelay))
    }

    @Test("born in flow: adding a rabbit-hole mid-session slows it from the next reach")
    func rabbitHoleBornInFlow() {
        let (engine, _) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        let yt = Target(type: .site, name: "youtube.com")
        #expect(engine.decide(yt) == .wait(30))                       // ordinary off-lane → gentle pause
        engine.settings.kryptonite.append(yt)                         // the in-flow "🐇 always slow this down"
        #expect(engine.decide(yt) == .wait(engine.settings.kryptoniteDelay))   // now a strong rabbit-hole pause
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .wait(engine.settings.kryptoniteDelay)) // incl. subdomains
    }

    @Test("a plan persisted before `blocked` existed decodes with an empty hold list")
    func planTolerantDecode() throws {
        let json = #"{"openFreely":[{"type":"site","name":"figma.com"}],"waits":[]}"#
        let plan = try JSONDecoder().decode(Plan.self, from: Data(json.utf8))
        #expect(plan.openFreely.count == 1)
        #expect(plan.blocked.isEmpty)
    }

    @Test("setIntent(intent:plan:) flows an LLM-built plan straight in")
    func intentPlanOverload() {
        let (engine, _) = makeEngine()
        let intent = Intent(rawText: "ship auth", summary: "ship auth", kind: .deepWork, plannedDuration: 60 * 60)
        let plan = Plan(openFreely: [Target(type: .site, name: "figma.com")], waits: [])
        engine.setIntent(intent, plan: plan)
        #expect(engine.decide(Target(type: .site, name: "figma.com")) == .open)
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(30))
    }

    @Test("setLearned stores then clears a per-kind correction")
    func learned() {
        let (engine, _) = makeEngine()
        engine.setLearned(key: "deepWork", allow: [Target(type: .site, name: "figma.com")], block: [])
        #expect(engine.settings.learned.first?.key == "deepWork")
        #expect(engine.settings.learned.first?.allow.first?.name == "figma.com")
        engine.setLearned(key: "deepWork", allow: [], block: [])
        #expect(engine.settings.learned.isEmpty)
    }
}

@Suite("consistency, not streaks")
struct ConsistencyTests {
    @Test("counts reclaimed time + distinct focused days, nothing to lose")
    func reclaimed() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let day: TimeInterval = 86_400
        let log = [
            CompletedSession(endedAt: now.addingTimeInterval(-1 * day), focusedMinutes: 50, intentSummary: "a", detours: 0),
            CompletedSession(endedAt: now.addingTimeInterval(-2 * day), focusedMinutes: 40, intentSummary: "b", detours: 1),
            CompletedSession(endedAt: now, focusedMinutes: 30, intentSummary: "c", detours: 0),
        ]
        let c = ConsistencyCalculator.compute(log: log, now: now)
        #expect(c.totalFocusedMinutes == 120)
        #expect(c.focusedDaysLast7 == 3)
        #expect(c.totalSessions == 3)
    }

    @Test("buckets the week by the injected calendar (local), not a UTC epoch line")
    func localWeekBuckets() {
        // Sunday 2025-06-15, ~12:06 PDT — safely mid-day so a session an hour
        // earlier shares the same local day/week under the LA calendar.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = Date(timeIntervalSince1970: 1_750_043_200)
        let log = [
            CompletedSession(endedAt: now.addingTimeInterval(-3600), focusedMinutes: 25, intentSummary: "a", detours: 0),
            CompletedSession(endedAt: now, focusedMinutes: 35, intentSummary: "b", detours: 0),
        ]
        let c = ConsistencyCalculator.compute(log: log, now: now, calendar: cal)
        #expect(c.reclaimedThisWeekMinutes == 60)   // both land in the current local week
        #expect(c.bestWeekMinutes == 60)
    }
}

// MARK: - Backend hardening regressions (the fixes from the 2026-06-26 review)

@Suite("plan finalize uses TargetMatcher")
struct FinalizeMatchingTests {
    func makeEngine(_ settings: Settings) -> SessionEngine {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        return SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
    }
    private let deepWork = Intent(rawText: "x", summary: "x", kind: .deepWork, plannedDuration: nil)

    @Test("a kryptonite domain is stripped from openFreely even when the plan lists a subdomain")
    func stripsKryptoniteSubdomain() {
        var settings = Settings.default
        settings.kryptonite = [Target(type: .site, name: "youtube.com")]
        let engine = makeEngine(settings)
        // plan explicitly opens a youtube SUBDOMAIN — exact .contains missed this
        engine.setIntent(deepWork, plan: Plan(openFreely: [Target(type: .site, name: "m.youtube.com")], waits: []))
        let open = engine.session.plan?.openFreely ?? []
        #expect(!open.contains { TargetMatcher.matches($0, anyOf: settings.kryptonite) })
    }

    @Test("a name-only safelist entry doesn't duplicate a bundle-id'd plan app")
    func dedupesNameOnlySafelist() {
        // Settings.default safelist carries name-only "Messages"
        let engine = makeEngine(.default)
        let plan = Plan(openFreely: [Target.app(bundleID: "com.apple.MobileSMS", name: "Messages")], waits: [])
        engine.setIntent(deepWork, plan: plan)
        let messages = (engine.session.plan?.openFreely ?? []).filter { $0.name == "Messages" }
        #expect(messages.count == 1)   // not duplicated by the name-only safelist union
    }
}

@Suite("state persistence is loss-resistant")
struct StateStoreTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("intentful-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("a corrupt state file is backed up, not silently discarded")
    func corruptFileIsPreserved() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.json")
        try Data("{ not valid json".utf8).write(to: url)

        let loaded = StateStore(url: url).load()
        #expect(loaded == .initial)                                   // safe fallback
        #expect(!FileManager.default.fileExists(atPath: url.path))    // original moved aside
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(leftovers.contains { $0.hasPrefix("state.corrupt-") })   // preserved for recovery
    }

    @Test("a file written before the version field still loads (defaults to v1, no wipe)")
    func legacyFileLoadsAsV1() throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let blob = try encoder.encode(PersistedState(version: 7, settings: .default, session: .idle, log: []))
        var dict = try JSONSerialization.jsonObject(with: blob) as! [String: Any]
        dict.removeValue(forKey: "version")   // simulate a pre-version file
        let stripped = try JSONSerialization.data(withJSONObject: dict)

        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PersistedState.self, from: stripped)
        #expect(decoded.version == 1)   // tolerant decode, not a thrown error → no reset
    }

    @Test("a healthy round-trip survives save then load")
    func roundTrips() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = StateStore(url: dir.appendingPathComponent("state.json"))
        var settings = Settings.default
        settings.learned = [LearnedMapping(key: "deepWork", allow: [Target(type: .site, name: "figma.com")])]
        let state = PersistedState(settings: settings, log: [
            CompletedSession(endedAt: Date(timeIntervalSince1970: 1_750_000_000), focusedMinutes: 42,
                             intentSummary: "ship it", detours: 1),
        ])
        try store.save(state)
        #expect(store.load() == state)
    }
}

// MARK: - AI-SHAPING: per-intent learning + the layered resolver (S2/S3)

@Suite("per-intent learning + lookup")
struct LearnedLookupTests {
    func base() -> Plan {
        Plan(openFreely: [Target(type: .app, name: "Xcode")], waits: [Target(type: .site, name: "x.com")])
    }

    @Test("normalize collapses casing, punctuation, stopwords")
    func normalize() {
        #expect(LearnedMapping.normalizeSummary("Reply to the Q3 memo!") == "reply q3 memo")
        #expect(LearnedMapping.normalizeSummary("reply  q3   memo") == "reply q3 memo")
        // same task, different phrasing → same key
        #expect(LearnedMapping.intentKey(forSummary: "Reply to the Q3 memo")
                == LearnedMapping.intentKey(forSummary: "reply q3 memo"))
    }

    @Test("exact per-intent mapping wins and reads as high confidence")
    func exactPerIntent() {
        let figma = Target(type: .site, name: "figma.com")
        let learned = [LearnedMapping(key: LearnedMapping.intentKey(forSummary: "design the q3 deck"),
                                      allow: [figma])]
        let r = LearnedLookup.resolve(base: base(), kind: .deepWork,
                                      summary: "design the q3 deck", learned: learned)
        #expect(r.source == .perIntentExact)
        #expect(r.confidence == .high)
        #expect(TargetMatcher.matches(figma, anyOf: r.plan.openFreely))
    }

    @Test("a near-identical intent matches fuzzily (medium), a different one does not")
    func fuzzyPerIntent() {
        let figma = Target(type: .site, name: "figma.com")
        let learned = [LearnedMapping(key: LearnedMapping.intentKey(forSummary: "design the q3 deck"),
                                      allow: [figma])]
        // "design q3 deck slides" shares design/q3/deck → Dice ≥ 0.6
        let hit = LearnedLookup.resolve(base: base(), kind: .deepWork,
                                        summary: "design q3 deck slides", learned: learned)
        #expect(hit.source == .perIntentFuzzy)
        #expect(hit.confidence == .medium)
        #expect(TargetMatcher.matches(figma, anyOf: hit.plan.openFreely))

        let miss = LearnedLookup.resolve(base: base(), kind: .deepWork,
                                         summary: "book a dentist appointment", learned: learned)
        #expect(miss.source == .kindBase)
        #expect(!TargetMatcher.matches(figma, anyOf: miss.plan.openFreely))
    }

    @Test("per-intent overrides per-kind for a conflicting target")
    func perIntentBeatsPerKind() {
        let slack = Target(type: .app, name: "Slack")
        let learned = [
            LearnedMapping(key: IntentKind.deepWork.rawValue, allow: [slack]),                      // kind: allow Slack
            LearnedMapping(key: LearnedMapping.intentKey(forSummary: "write the memo"), block: [slack]), // this intent: block it
        ]
        let r = LearnedLookup.resolve(base: base(), kind: .deepWork,
                                      summary: "write the memo", learned: learned)
        #expect(r.source == .perIntentExact)
        #expect(!TargetMatcher.matches(slack, anyOf: r.plan.openFreely))   // per-intent block wins
        #expect(TargetMatcher.matches(slack, anyOf: r.plan.waits))
    }

    @Test("per-kind learned alone → high; bare known-kind base → medium; unknown → low")
    func confidenceLevels() {
        let perKind = LearnedLookup.resolve(base: base(), kind: .deepWork, summary: "ship the thing",
                                            learned: [LearnedMapping(key: IntentKind.deepWork.rawValue,
                                                                     allow: [Target(type: .app, name: "Terminal")])])
        #expect(perKind.source == .perKindLearned)
        #expect(perKind.confidence == .high)

        let known = LearnedLookup.resolve(base: base(), kind: .deepWork, summary: "ship the thing", learned: [])
        #expect(known.source == .kindBase)
        #expect(known.confidence == .medium)

        let unknown = LearnedLookup.resolve(base: base(), kind: .unknown, summary: "??", learned: [])
        #expect(unknown.confidence == .low)
    }

    @Test("Dice coefficient: identical=1, disjoint=0, order-insensitive")
    func dice() {
        #expect(LearnedLookup.diceCoefficient(["a", "b"], ["b", "a"]) == 1.0)
        #expect(LearnedLookup.diceCoefficient(["a"], ["b"]) == 0.0)
    }
}
