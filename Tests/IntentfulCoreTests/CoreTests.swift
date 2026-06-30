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
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(8))
    }

    @Test("a set-aside target is a hard wall, even when the intent would allow it (ADR-0017)")
    func setAside() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        settings.kryptonite = [Target(type: .site, name: "github.com")]
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        // the wall: held for the session, escapable only by ending it / ⌃⌥⌘-Esc — never a pause
        #expect(engine.decide(Target(type: .site, name: "github.com")) == .block)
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
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(8))
        engine.allow(Target(type: .site, name: "youtube.com"))
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .open)
        engine.disallow(Target(type: .site, name: "youtube.com"))
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(8))
    }

    @Test("the set-aside wall wins over the safelist")
    func setAsideWins() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        let gh = Target(type: .site, name: "github.com")
        settings.kryptonite = [gh]
        settings.safelist.append(gh)
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(gh) == .block)   // walled, even though it's also safelisted
    }

    @Test("the block list is a STANDING wall — it bites with no active session (ADR-0019)")
    func blockListAlwaysOn() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        let yt = Target(type: .site, name: "youtube.com")
        settings.kryptonite = [yt]
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        #expect(engine.session.phase == .idle)                                         // no session started
        #expect(engine.decide(yt) == .block)                                           // walled anyway
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .block)   // incl. subdomains
        #expect(engine.decide(Target(type: .site, name: "github.com")) == .open)       // everything else flows freely idle
    }

    @Test("there is no intensity dial — off-lane is always the one-breath pause (ADR-0017)")
    func noIntensityDial() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        settings.enforcementIntensity = .hard   // the dead field — decide() must ignore it
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(SessionEngine.oneBreath))  // gray, not walled — fixed breath
        #expect(engine.decide(Target(type: .site, name: "github.com")) == .open)                            // the lane still opens
    }

    @Test("blockForSession holds a target (incl. subdomains); allow lifts it")
    func notThisSession() {
        let (engine, _) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        let yt = Target(type: .site, name: "youtube.com")
        #expect(engine.decide(yt) == .wait(8))     // ordinary off-lane → a warm pause
        engine.blockForSession(yt)
        #expect(engine.decide(yt) == .block)         // now held
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .block)
        engine.allow(yt)
        #expect(engine.decide(yt) == .open)          // allow lifts the hold and opens
    }

    @Test("a set-aside target stays out of every plan lane — decide() owns the wall directly")
    func setAsideFinalizesToNoLane() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        var settings = Settings.default
        let yt = Target(type: .site, name: "youtube.com")
        settings.kryptonite = [yt]
        let engine = SessionEngine(persisted: PersistedState(settings: settings), clock: clock)
        engine.setIntent("write the Q3 memo for 45m")
        #expect(engine.decide(yt) == .block)                                          // walled by the settings check
        let plan = engine.session.plan
        #expect(plan?.blocked.contains { TargetMatcher.matches($0, yt) } == false)   // not via a plan lane
        #expect(plan?.openFreely.contains { TargetMatcher.matches($0, yt) } == false) // never opens
        #expect(plan?.waits.contains { TargetMatcher.matches($0, yt) } == false)      // the settings check, not a lane
    }


    @Test("born in flow: setting a target aside mid-session walls it from the next reach")
    func setAsideBornInFlow() {
        let (engine, _) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        let yt = Target(type: .site, name: "youtube.com")
        #expect(engine.decide(yt) == .wait(8))                       // ordinary off-lane → one breath
        engine.settings.kryptonite.append(yt)                         // the in-flow "set this aside"
        #expect(engine.decide(yt) == .block)                          // now a wall
        #expect(engine.decide(Target(type: .site, name: "m.youtube.com")) == .block) // incl. subdomains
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
        #expect(engine.decide(Target(type: .site, name: "youtube.com")) == .wait(8))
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

// MARK: - Rung 1: the cold-start behavioural prior (UsagePrior)

@Suite("cold-start usage prior")
struct UsagePriorTests {
    // Convenience: a code-category candidate with an explicit use-count.
    func code(_ name: String, _ bundleID: String, useCount: Int = 0,
              running: Bool = false, lastUsedDaysAgo: Double? = nil, activations: Int = 0) -> UsageCandidate {
        UsageCandidate(target: .app(bundleID: bundleID, name: name), category: .code,
                       useCount: useCount, lastUsedDaysAgo: lastUsedDaysAgo,
                       running: running, activationCount: activations)
    }

    @Test("the Xcode trap dies cold: VSCode (162) beats Xcode (14), zero sessions, no LLM")
    func vscodeBeatsXcode() {
        let cands = [code("Visual Studio Code", "com.microsoft.VSCode", useCount: 162),
                     code("Xcode", "com.apple.dt.Xcode", useCount: 14)]
        let picks = UsagePrior.rank(in: [.code], candidates: cands)
        #expect(picks.map(\.name) == ["Visual Studio Code"])   // top only; 14 < 50% of 162
    }

    @Test("a running, recently-used Xcode still can't overturn VSCode's lifetime lead")
    func frequencyDominatesBoosts() {
        let cands = [code("Visual Studio Code", "com.microsoft.VSCode", useCount: 162),
                     code("Xcode", "com.apple.dt.Xcode", useCount: 14, running: true, lastUsedDaysAgo: 0)]
        #expect(UsagePrior.rank(in: [.code], candidates: cands).first?.name == "Visual Studio Code")
    }

    @Test("co-tools within 50% ride along; the next one breaks the chain")
    func fiftyPercentRunnerUp() {
        let cands = [code("Visual Studio Code", "com.microsoft.VSCode", useCount: 100),
                     code("Cursor", "com.cursor.cursor", useCount: 60),   // >= 50 → in
                     code("Zed", "dev.zed.Zed", useCount: 40)]            // < 50 → out
        #expect(Set(UsagePrior.rank(in: [.code], candidates: cands).map(\.name)) == ["Visual Studio Code", "Cursor"])
    }

    @Test("when behaviour is silent, the single most-famous installed app is the honest floor")
    func famousFloorWhenNoSignal() {
        let cands = [code("Visual Studio Code", "com.microsoft.VSCode"),   // useCount 0, nothing running/recent
                     code("Xcode", "com.apple.dt.Xcode")]
        // no fan-out of never-opened apps: exactly one, the most famous (Xcode heads the table)
        #expect(UsagePrior.rank(in: [.code], candidates: cands).map(\.name) == ["Xcode"])
    }

    @Test("recency/running rank a null-use-count app above a never-touched one")
    func ensembleFillsNulls() {
        let cands = [code("Zed", "dev.zed.Zed", running: true),            // score 25
                     code("Nova", "com.panic.Nova")]                       // score 0
        #expect(UsagePrior.rank(in: [.code], candidates: cands).map(\.name) == ["Zed"])
    }

    @Test("no candidate in the category → empty (the base sites + safelist still carry the lane)")
    func emptyWhenNoCategoryMatch() {
        let cands = [UsageCandidate(target: .app(bundleID: "com.apple.Music", name: "Music"), category: .music, useCount: 99)]
        #expect(UsagePrior.rank(in: [.code], candidates: cands).isEmpty)
    }

    @Test("category inference reads the words, not the LLM")
    func categoryInference() {
        #expect(CategoryInference.infer("code the parser") == .code)
        #expect(CategoryInference.infer("fix the bug") == .code)        // canonical phrasing, not just "fix bug"
        #expect(CategoryInference.infer("design the onboarding screens") == .design)
        #expect(CategoryInference.infer("reply to investors") == .mail)
        #expect(CategoryInference.infer("chat about q3") == .chat)      // word at the start, no leading space
        #expect(CategoryInference.infer("xyzzy nothing here") == nil)   // no keyword → defer to kind
    }

    @Test("no keyword → fall back to the kind's categories")
    func coldStartFallsBackToKind() {
        // "ship it" hits the code keyword, so force a keyword-free utterance and lean on kind.
        let cands = [UsageCandidate(target: .app(bundleID: "com.figma.Desktop", name: "Figma"),
                                    category: .design, useCount: 50)]
        let picks = UsagePrior.coldStartApps(summary: "the thing", kind: .deepWork, candidates: cands)
        #expect(picks.map(\.name) == ["Figma"])   // deepWork → [code, write, design] includes Figma's .design
    }
}

// MARK: - Rung 1: the resolver swaps famous apps for the behavioural pick on cold start

@Suite("cold-start fill in the resolver")
struct ColdStartResolveTests {
    func base() -> Plan {
        Plan(openFreely: [Target(type: .app, name: "Xcode"), Target(type: .site, name: "github.com")],
             waits: [Target(type: .site, name: "x.com")])
    }
    func cands() -> [UsageCandidate] {
        [UsageCandidate(target: .app(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code"),
                        category: .code, useCount: 162),
         UsageCandidate(target: .app(bundleID: "com.apple.dt.Xcode", name: "Xcode"),
                        category: .code, useCount: 14)]
    }

    @Test("a fresh 'code …' intent suggests VSCode, not Xcode — and keeps the base sites")
    func coldStartSwapsApps() {
        let r = LearnedLookup.resolve(base: base(), kind: .deepWork, summary: "code the parser",
                                      learned: [], usageCandidates: cands())
        #expect(r.source == .coldStartUsage)
        #expect(r.confidence == .medium)
        let names = r.plan.openFreely.map(\.name)
        #expect(names.contains("Visual Studio Code"))
        #expect(!names.contains("Xcode"))                  // the famous base app is replaced
        #expect(r.plan.openFreely.contains { $0.type == .site && $0.name == "github.com" })  // base sites kept
    }

    @Test("a learned mapping wins — the usage prior does NOT fire over real memory")
    func learnedBeatsColdStart() {
        let learned = [LearnedMapping(key: LearnedMapping.intentKey(forSummary: "code the parser"),
                                      allow: [Target(type: .app, name: "Slack")])]
        let r = LearnedLookup.resolve(base: base(), kind: .deepWork, summary: "code the parser",
                                      learned: learned, usageCandidates: cands())
        #expect(r.source == .perIntentExact)
        #expect(!r.plan.openFreely.contains { $0.name == "Visual Studio Code" })   // prior suppressed
        #expect(r.plan.openFreely.contains { $0.name == "Slack" })
    }

    @Test("no candidates → unchanged behaviour (still .kindBase, base apps intact)")
    func noCandidatesNoChange() {
        let r = LearnedLookup.resolve(base: base(), kind: .deepWork, summary: "code the parser", learned: [])
        #expect(r.source == .kindBase)
        #expect(r.plan.openFreely.contains { $0.name == "Xcode" })
    }
}

// MARK: - Rung 4: the private replay log

@Suite("session log (Rung 4)")
struct SessionLogTests {
    @Test("time-of-day buckets by local hour")
    func todBuckets() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int) -> TimeOfDay {
            TimeOfDay.from(cal.date(from: DateComponents(year: 2026, month: 6, day: 30, hour: hour))!, calendar: cal)
        }
        #expect(at(9) == .morning)
        #expect(at(14) == .afternoon)
        #expect(at(19) == .evening)
        #expect(at(23) == .night)
        #expect(at(3) == .night)
    }

    @Test("an entry written before some fields existed decodes with safe defaults")
    func tolerantDecode() throws {
        let json = #"{"rawUtterance":"code the parser","predicted":[],"confirmed":[]}"#
        let e = try JSONDecoder().decode(SessionLogEntry.self, from: Data(json.utf8))
        #expect(e.rawUtterance == "code the parser")
        #expect(e.summary == "")          // defaulted (older log without the summary field)
        #expect(e.tod == .morning)        // defaulted
        #expect(e.source == .kindBase)    // defaulted
        #expect(e.confidence == .low)     // defaulted
        #expect(e.kind == .unknown)       // defaulted
    }

    @Test("an unrecognised enum rawValue falls back, never blocks the load")
    func unknownEnumIsTolerated() throws {
        let json = #"{"rawUtterance":"x","source":"someFutureSource","tod":"dawn","predicted":[],"confirmed":[]}"#
        let e = try JSONDecoder().decode(SessionLogEntry.self, from: Data(json.utf8))
        #expect(e.source == .kindBase)    // unknown source → default, not a thrown error
        #expect(e.tod == .morning)        // unknown tod → default
    }

    @Test("logSessionStart appends and rides the snapshot")
    func engineAppendsAndSnapshots() {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_750_000_000))
        let engine = SessionEngine(persisted: .initial, clock: clock)
        engine.logSessionStart(rawUtterance: "code the parser", summary: "code the parser", kind: .deepWork,
                               source: .coldStartUsage, confidence: .medium,
                               predicted: [Target(type: .app, name: "Visual Studio Code")],
                               confirmed: [Target(type: .app, name: "Visual Studio Code")])
        #expect(engine.sessionLog.count == 1)
        #expect(engine.snapshot().sessionLog.first?.source == .coldStartUsage)
        #expect(engine.snapshot().sessionLog.first?.rawUtterance == "code the parser")
    }

    @Test("a state file written before sessionLog existed loads with an empty log (no wipe)")
    func sessionLogTolerantTopLevel() throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let blob = try encoder.encode(PersistedState(settings: .default))
        var dict = try JSONSerialization.jsonObject(with: blob) as! [String: Any]
        dict.removeValue(forKey: "sessionLog")
        let stripped = try JSONSerialization.data(withJSONObject: dict)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PersistedState.self, from: stripped)
        #expect(decoded.sessionLog.isEmpty)
    }

    @Test("the export round-trips and stamps the schema")
    func exportRoundTrips() throws {
        let entry = SessionLogEntry(when: Date(timeIntervalSince1970: 1_750_000_000), tod: .morning,
                                    rawUtterance: "code the parser", summary: "code the parser", kind: .deepWork,
                                    source: .coldStartUsage, confidence: .medium,
                                    predicted: [Target.app(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")],
                                    confirmed: [Target.app(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")])
        let data = try SessionLogExport(exportedAt: Date(timeIntervalSince1970: 1_750_000_100), entries: [entry]).json()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(SessionLogExport.self, from: data)
        #expect(back.schema == SessionLogExport.schema)
        #expect(back.entries == [entry])
    }
}

// MARK: - MCP-GATE Phase 0: the kept-ideas store (park the good)

@Suite("kept ideas (mcp-gate)")
struct KeptIdeasTests {
    func makeEngine(at t: TimeInterval = 1_750_000_000) -> (SessionEngine, ManualClock) {
        let clock = ManualClock(Date(timeIntervalSince1970: t))
        return (SessionEngine(persisted: .initial, clock: clock, parser: RuleBasedIntentParser()), clock)
    }

    @Test("keep stamps capturedAt from the clock and captures the live intent")
    func keepStampsContext() {
        let (engine, clock) = makeEngine()
        engine.setIntent("write the Q3 memo for 45m")
        let idea = engine.keep(summary: "survey how people work with AI", capturedPrompt: "build a tally form…")
        #expect(idea.capturedAt == clock.now)
        #expect(idea.keptFromIntent == "write the Q3 memo")
        #expect(idea.keptFromKind == .deepWork)
        #expect(idea.capturedPrompt == "build a tally form…")
        #expect(idea.status == .kept)
        #expect(idea.source == .spawnFork)
        #expect(engine.openKept().count == 1)
    }

    @Test("ingest is idempotent by id and fills the intent the relay can't see")
    func ingestIdempotent() {
        let (engine, _) = makeEngine()
        engine.setIntent("ship v1")
        let inbox = ParkInbox(id: UUID(), summary: "idea A", capturedPrompt: "draft…",
                              source: .claudeInitiated, capturedAt: 1_750_000_500)
        let a = engine.ingest(inbox)
        let b = engine.ingest(inbox)                  // same id → no-op
        #expect(a.id == b.id)
        #expect(engine.keptIdeas.count == 1)
        #expect(a.capturedAt == Date(timeIntervalSince1970: 1_750_000_500))
        #expect(a.keptFromIntent == "ship v1")        // filled at ingest, not on the wire
        #expect(a.source == .claudeInitiated)
    }

    @Test("pruneResolved trims resolved history but NEVER removes a kept idea")
    func pruneSpacesKept() {
        let (engine, clock) = makeEngine()
        engine.setIntent("ship v1")
        let live = engine.keep(summary: "keep me")    // stays .kept forever
        for n in 0..<5 {
            let k = engine.keep(summary: "old \(n)")
            clock.advance(minutes: 1)
            engine.resolveKept(id: k.id, to: .done)    // resolvedAt increases each loop
        }
        engine.pruneResolved(max: 2)
        #expect(engine.keptIdeas.contains { $0.id == live.id })                  // the kept one survives
        #expect(engine.keptIdeas.filter { $0.status.isResolved }.count == 2)     // resolved capped
        #expect(engine.openKept().count == 1)
    }

    @Test("keptSince / keptToday window the still-kept ideas")
    func sinceAndToday() {
        let (engine, clock) = makeEngine()
        engine.setIntent("ship v1")
        let sessionStart = clock.now
        clock.advance(minutes: 5)
        let a = engine.keep(summary: "during session")
        #expect(engine.keptSince(sessionStart).contains { $0.id == a.id })
        #expect(engine.keptSince(clock.now.addingTimeInterval(60)).isEmpty)      // captured before the cutoff
        #expect(engine.keptToday().contains { $0.id == a.id })
    }

    @Test("keptFrom recalls via exact-or-fuzzy intent match, not a stranger")
    func keptFromFuzzy() {
        let (engine, _) = makeEngine()
        engine.setIntent("plan the team offsite")
        let a = engine.keep(summary: "book the venue")
        #expect(engine.keptFrom(intentSummary: "plan team offsite").contains { $0.id == a.id })       // normalized exact
        #expect(engine.keptFrom(intentSummary: "plan our team offsite trip").contains { $0.id == a.id }) // Dice ≥ 0.6
        #expect(engine.keptFrom(intentSummary: "watch funny videos").isEmpty)                          // disjoint
    }

    @Test("resolveKept transitions only a kept idea, stamps resolvedAt + a hand-off note")
    func resolveTransitions() {
        let (engine, clock) = makeEngine()
        engine.setIntent("ship v1")
        let k = engine.keep(summary: "idea")
        clock.advance(minutes: 3)
        let resolved = engine.resolveKept(id: k.id, to: .scheduled, note: "→ calendar")
        #expect(resolved?.status == .scheduled)
        #expect(resolved?.resolvedAt == clock.now)
        #expect(resolved?.handoffNote == "→ calendar")
        #expect(engine.resolveKept(id: k.id, to: .done) == nil)        // already resolved → no-op
        let k2 = engine.keep(summary: "idea2")
        #expect(engine.resolveKept(id: k2.id, to: .kept) == nil)       // .kept is not a terminal status
    }

    @Test("graduateKept marks graduated and returns a parsed intent")
    func graduate() {
        let (engine, _) = makeEngine()
        engine.setIntent("ship v1")
        let k = engine.keep(summary: "write the launch post for 30m")
        let intent = engine.graduateKept(id: k.id)
        #expect(intent?.summary == "write the launch post")
        #expect(intent?.plannedDuration == TimeInterval(30 * 60))
        #expect(engine.keptIdeas.first { $0.id == k.id }?.status == .graduated)
        #expect(engine.graduateKept(id: k.id) == nil)                  // not .kept anymore
    }

    @Test("snapshot round-trips keptIdeas + mcpAudit through the store's JSON conventions")
    func snapshotRoundTrips() throws {
        let (engine, _) = makeEngine()
        engine.setIntent("ship v1")
        engine.keep(summary: "idea")
        engine.logMCPExchange(tool: .checkAlignment, inbound: "task", outbound: "continue",
                              privacy: .onDeviceOnly, crossedIntent: false)
        let snap = engine.snapshot()
        #expect(snap.keptIdeas.count == 1)
        #expect(snap.mcpAudit.count == 1)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(PersistedState.self, from: try enc.encode(snap))
        #expect(back == snap)
    }

    @Test("logMCPExchange rolls oldest-first at the cap")
    func auditRolls() {
        let (engine, _) = makeEngine()
        for n in 0..<10 {
            engine.logMCPExchange(tool: .intentStatus, inbound: "\(n)", outbound: "active",
                                  privacy: .onDeviceOnly, crossedIntent: false, max: 5)
        }
        #expect(engine.mcpAudit.count == 5)
        #expect(engine.mcpAudit.first?.inbound == "5")   // oldest five dropped
        #expect(engine.mcpAudit.last?.inbound == "9")
    }

    @Test("a state file written before keptIdeas/mcpAudit existed loads with empty stores (no wipe)")
    func tolerantTopLevel() throws {
        let (engine, _) = makeEngine()
        engine.setIntent("ship v1")
        engine.keep(summary: "idea")
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        var dict = try JSONSerialization.jsonObject(with: try enc.encode(engine.snapshot())) as! [String: Any]
        dict.removeValue(forKey: "keptIdeas")
        dict.removeValue(forKey: "mcpAudit")
        let stripped = try JSONSerialization.data(withJSONObject: dict)
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(PersistedState.self, from: stripped)
        #expect(back.keptIdeas.isEmpty)
        #expect(back.mcpAudit.isEmpty)
    }

    @Test("KeptIdea tolerates a partial record + an unknown enum rawValue")
    func keptIdeaTolerantDecode() throws {
        let json = #"{"summary":"idea","status":"someFutureStatus","source":"fromTheFuture"}"#
        let k = try JSONDecoder().decode(KeptIdea.self, from: Data(json.utf8))
        #expect(k.summary == "idea")
        #expect(k.status == .kept)          // unknown rawValue → safe default (not a thrown error)
        #expect(k.source == .manual)        // unknown rawValue → safe default
        #expect(k.capturedPrompt == "")     // missing → default
        #expect(k.resurfacedCount == 0)
    }

    @Test("ingest onto an already-resolved id returns it without resurrecting to .kept")
    func ingestDoesNotResurrect() {
        let (engine, _) = makeEngine()
        engine.setIntent("ship v1")
        let inbox = ParkInbox(id: UUID(), summary: "idea", capturedAt: 1_750_000_500)
        let first = engine.ingest(inbox)
        engine.resolveKept(id: first.id, to: .done)
        let again = engine.ingest(inbox)    // launch-reconcile AFTER triage must not undo it
        #expect(again.status == .done)
        #expect(engine.keptIdeas.count == 1)
    }
}

// MARK: - MCP-GATE Phase 0: alignment value types + the relay ⟷ app wire contracts

@Suite("alignment + mcp wire (mcp-gate)")
struct AlignmentWireTests {
    @Test("cosineSimilarity: identical=1, orthogonal=0, mismatched/empty/zero-norm=0")
    func cosine() {
        #expect(cosineSimilarity([1, 0, 0], [1, 0, 0]) == 1)
        #expect(cosineSimilarity([1, 0], [0, 1]) == 0)
        #expect(cosineSimilarity([1, 2, 3], []) == 0)        // mismatched length
        #expect(cosineSimilarity([0, 0], [0, 0]) == 0)       // zero norm
        #expect(abs(cosineSimilarity([1, 1], [1, 0]) - 0.7071) < 0.001)
    }

    @Test("AlignmentResult.failOpen biases aligned; confidenceBucket coarsens the float")
    func failOpenAndBucket() {
        #expect(AlignmentResult.failOpen.verdict == .aligned)
        #expect(AlignmentResult.failOpen.source == .fallbackOpen)
        #expect(AlignmentResult.failOpen.confidence == 0)
        #expect(AlignmentResult(verdict: .divergent, confidence: 0.2, source: .embedding).confidenceBucket == .low)
        #expect(AlignmentResult(verdict: .divergent, confidence: 0.5, source: .embedding).confidenceBucket == .medium)
        #expect(AlignmentResult(verdict: .divergent, confidence: 0.9, source: .model).confidenceBucket == .high)
    }

    @Test("MCPFiles write/read/list/delete round-trip in a flat directory")
    func filesRoundTrip() {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("intentful-mcp-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let status = MCPStatus(active: true, tier: 0, startedAt: 1_750_000_000, heartbeat: 1_750_000_100)
        #expect(MCPFiles.write(status, to: MCPFiles.statusFile, base: base))
        #expect(MCPFiles.read(MCPStatus.self, from: MCPFiles.statusFile, base: base) == status)

        let req = MCPRequest(callId: "abc", clientSessionId: "claude-code:/x:pid-1",
                             taskSummary: "build a survey", createdAt: 1, expiresAt: 13)
        let name = MCPFiles.requestName(req.callId)
        #expect(MCPFiles.write(req, to: name, base: base))
        #expect(MCPFiles.names(withPrefix: MCPFiles.requestPrefix, base: base) == [name])
        MCPFiles.delete(name, base: base)
        #expect(MCPFiles.names(withPrefix: MCPFiles.requestPrefix, base: base).isEmpty)
    }

    @Test("the verdict + park wire records survive a Codable round-trip")
    func wireCodable() throws {
        let reply = MCPReply(callId: "9c2f", verdict: .divergent, decidedAt: 1_750_000_200, confidence: .high)
        let park = ParkInbox(summary: "survey idea", capturedPrompt: "draft…", capturedAt: 1_750_000_000)
        let dec = JSONDecoder()
        #expect(try dec.decode(MCPReply.self, from: JSONEncoder().encode(reply)) == reply)
        let backPark = try dec.decode(ParkInbox.self, from: JSONEncoder().encode(park))
        #expect(backPark == park)
        #expect(backPark.source == .claudeInitiated)   // the default a park_vector inbox carries
    }

    @Test("MCPStatus.isFresh respects the TTL self-expiry window (exclusive at the boundary)")
    func freshness() {
        let s = MCPStatus(active: true, tier: 0, startedAt: 100, heartbeat: 1000)
        #expect(s.isFresh(now: 1000 + MCPFiles.statusTTL - 1))
        #expect(!s.isFresh(now: 1000 + MCPFiles.statusTTL))       // exactly TTL old → already stale (fail open)
        #expect(!s.isFresh(now: 1000 + MCPFiles.statusTTL + 1))
    }

    @Test("confidenceBucket cut points: <0.34 low · [0.34,0.67) medium · >=0.67 high")
    func bucketBoundaries() {
        func bucket(_ c: Double) -> Confidence {
            AlignmentResult(verdict: .aligned, confidence: c, source: .embedding).confidenceBucket
        }
        #expect(bucket(0.33) == .low)
        #expect(bucket(0.34) == .medium)
        #expect(bucket(0.66) == .medium)
        #expect(bucket(0.67) == .high)
    }

    @Test("MCPExchange + the durable ParkInbox tolerate partial records + unknown enum rawValues")
    func wireTolerantDecode() throws {
        let dec = JSONDecoder()
        let ex = try dec.decode(MCPExchange.self,
                                from: Data(#"{"inbound":"t","tool":"futureTool","privacy":"futureTier"}"#.utf8))
        #expect(ex.inbound == "t")
        #expect(ex.tool == .checkAlignment)     // unknown rawValue → safe default
        #expect(ex.privacy == .onDeviceOnly)    // unknown rawValue → safe default
        #expect(ex.crossedIntent == false)
        // ParkInbox is the durable record — a partial file must DECODE (fail open), not throw.
        let park = try dec.decode(ParkInbox.self, from: Data(#"{"summary":"keep me"}"#.utf8))
        #expect(park.summary == "keep me")
        #expect(park.capturedPrompt == "")      // missing non-optional → defaulted, not thrown
        #expect(park.source == .claudeInitiated)
        #expect(park.capturedAt == 0)
    }

    @Test("a clientSessionId with path separators writes a single FLAT sess_ file")
    func sessionFilenameStaysFlat() {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("intentful-mcp-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let sess = MCPSession(clientSessionId: "claude-code:/Users/d/x:pid-1", clientName: "claude-code",
                              root: "/Users/d/x", connectedAt: 1, heartbeat: 1)
        let name = MCPFiles.sessionName(sess.clientSessionId)
        #expect(!name.contains("/"))            // no separator survives → never routed into a subdir
        #expect(MCPFiles.write(sess, to: name, base: base))
        #expect(MCPFiles.names(withPrefix: MCPFiles.sessionPrefix, base: base) == [name])   // landed directly in mcp/
    }
}

// MARK: - MCP-GATE Phase 3: the on-device alignment judge (pure gate + replay log)

@Suite("alignment judge (mcp-gate)")
struct AlignmentJudgeTests {
    func makeEngine(at t: TimeInterval = 1_750_000_000) -> (SessionEngine, ManualClock) {
        let clock = ManualClock(Date(timeIntervalSince1970: t))
        return (SessionEngine(persisted: .initial, clock: clock, parser: RuleBasedIntentParser()), clock)
    }

    @Test("stage-1 gate: clearly-aligned aligns, clearly-off diverges, the band escalates")
    func stageOneGate() {
        #expect(stageOneVerdict(similarity: 0.80) == .aligned)
        #expect(stageOneVerdict(similarity: 0.20) == .divergent)
        #expect(stageOneVerdict(similarity: 0.42) == nil)        // borderline → escalate to the model
    }

    @Test("stage-1 cut points are inclusive at the thresholds")
    func stageOneBoundaries() {
        let t = AlignmentThresholds.default        // 0.55 / 0.30
        #expect(stageOneVerdict(similarity: 0.55, thresholds: t) == .aligned)
        #expect(stageOneVerdict(similarity: 0.54, thresholds: t) == nil)
        #expect(stageOneVerdict(similarity: 0.30, thresholds: t) == .divergent)
        #expect(stageOneVerdict(similarity: 0.31, thresholds: t) == nil)
    }

    @Test("logAlignment rides the snapshot and rolls at the cap")
    func logAlignmentRollsAndSnapshots() {
        let (engine, _) = makeEngine()
        for n in 0..<8 {
            engine.logAlignment(intentSummary: "ship v1", taskSummary: "task \(n)",
                                result: AlignmentResult(verdict: .divergent, confidence: 0.7, source: .embedding, similarity: 0.2),
                                max: 5)
        }
        #expect(engine.alignmentLog.count == 5)
        #expect(engine.alignmentLog.first?.taskSummary == "task 3")   // oldest three dropped
        #expect(engine.snapshot().alignmentLog.count == 5)            // rides the snapshot
    }

    @Test("recordAlignmentChoice stamps the entry for THIS callId, never the last or a stranger (M1)")
    func recordChoice() {
        let (engine, _) = makeEngine()
        engine.logAlignment(callId: "A", intentSummary: "ship v1", taskSummary: "survey idea",
                            result: AlignmentResult(verdict: .divergent, confidence: 0.7, source: .model, similarity: 0.4))
        // a LATER, aligned (never-forked) judgement arrives before the user answers fork A
        engine.logAlignment(callId: "B", intentSummary: "ship v1", taskSummary: "aligned task",
                            result: AlignmentResult(verdict: .aligned, confidence: 0.8, source: .embedding, similarity: 0.8))
        // resolving fork A labels A — NOT the most-recent entry B (the bug M1 fixed)
        engine.recordAlignmentChoice(.later, forCallId: "A")
        #expect(engine.alignmentLog.first(where: { $0.callId == "A" })?.choice == .later)
        #expect(engine.alignmentLog.first(where: { $0.callId == "B" })?.choice == AlignmentChoice.none)
        // a second choice can't overwrite a labelled entry
        engine.recordAlignmentChoice(.now, forCallId: "A")
        #expect(engine.alignmentLog.first(where: { $0.callId == "A" })?.choice == .later)
        // an unknown / empty callId (e.g. the debug fork) is a no-op — never mislabels
        engine.recordAlignmentChoice(.now, forCallId: "Z")
        engine.recordAlignmentChoice(.now, forCallId: "")
        #expect(engine.alignmentLog.first(where: { $0.callId == "B" })?.choice == AlignmentChoice.none)
    }

    @Test("AlignmentLogEntry tolerates a partial record + unknown enum rawValues")
    func tolerantDecode() throws {
        let json = #"{"taskSummary":"x","source":"futureStage","verdict":"meh","choice":"maybe"}"#
        let e = try JSONDecoder().decode(AlignmentLogEntry.self, from: Data(json.utf8))
        #expect(e.taskSummary == "x")
        #expect(e.source == .fallbackOpen)   // unknown → safe default
        #expect(e.verdict == .aligned)       // unknown → safe default (fail-open bias)
        #expect(e.choice == .none)           // unknown → safe default
        #expect(e.similarity == nil)
    }

    @Test("a state file written before alignmentLog existed loads with an empty log")
    func tolerantTopLevel() throws {
        let (engine, _) = makeEngine()
        engine.logAlignment(intentSummary: "ship v1", taskSummary: "x",
                            result: AlignmentResult(verdict: .aligned, confidence: 0.9, source: .embedding, similarity: 0.8))
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        var dict = try JSONSerialization.jsonObject(with: try enc.encode(engine.snapshot())) as! [String: Any]
        dict.removeValue(forKey: "alignmentLog")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(PersistedState.self, from: try JSONSerialization.data(withJSONObject: dict))
        #expect(back.alignmentLog.isEmpty)
    }
}
