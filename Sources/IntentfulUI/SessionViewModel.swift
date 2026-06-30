import Foundation
import SwiftUI
import AppKit
import IntentfulCore
import IntentfulIntelligence

/// What the actuator should present for an off-lane target (nil = let it open).
/// `pause` auto-releases after `seconds`; `hold` is "not this session" — held.
public enum Friction: Equatable, Sendable {
    case pause(seconds: Int, strong: Bool)
    case hold
}

/// Wraps the headless SessionEngine for SwiftUI: publishes state, ticks a 1s
/// timer so time-based transitions (focusing -> expired) happen live.
@MainActor
public final class SessionViewModel: ObservableObject {
    @Published public var draft: String = ""
    @Published public private(set) var phase: SessionPhase = .idle
    @Published public private(set) var intentSummary: String = ""
    @Published public private(set) var totalMinutes: Int? = nil
    @Published public private(set) var elapsed: TimeInterval = 0
    @Published public private(set) var breakRemaining: TimeInterval = 0
    @Published public private(set) var justFinished: CompletedSession? = nil
    @Published public private(set) var isPreparing = false
    /// Transient: an off-lane app was just parked — the morphing island grows to
    /// show the warm guide + options. Set by the activation watcher; cleared on an
    /// action or timeout. Runtime-only (closures, never persisted). See `Island.swift`.
    @Published public var islandBlock: IslandBlock?
    @Published public var durationChoice: DurationChoice = .auto
    /// Friction runs whenever you're in a session — no manual toggle to forget. The
    /// dev guard (armed set) bounds it, not an on/off switch. Panic drops it for the
    /// current session; the next `start()` re-arms.
    @Published public var enforcementEnabled = true

    // Dev enforcement guard (see DevGuard.swift): while building the disruptive
    // actuator, ONLY armed targets actually get friction/block; everything else
    // that would be enforced is shadow-logged, not disrupted. Default: armed.
    @Published public var devGuardArmed = true
    @Published public var armedTargets: [Target] = SessionViewModel.devArmedDefault
    @Published public private(set) var shadowLog: [ShadowEvent] = []

    // Shaping (Screen B) state
    @Published public var stage: GateStage = .intent
    @Published public private(set) var shapingIntent: Intent? = nil
    @Published public var selectedApps: [Target] = []
    @Published public var selectedSites: [Target] = []
    @Published public var autoCloseOthers = false

    // Inline shape (the Screen-A "✦ shaped this" float — AI-SHAPING S1). As the user
    // types, `refreshInline()` paints a rules+learned lane instantly and then quietly
    // refines it with the LLM, so the default action is just "start" — no Screen-B
    // detour. `inlineApps`/`inlineSites` are the editable selection (inline ＋/－).
    @Published public private(set) var inlineLane: ShapedLane? = nil
    @Published public private(set) var inlineApps: [Target] = []
    @Published public private(set) var inlineSites: [Target] = []
    /// Set once the user removes/edits an inline pick, so the background refine never
    /// yanks their selection out from under them (mirrors `userShapedGrid`).
    private var inlineUserEdited = false
    private var inlineRefineTask: Task<Void, Never>?

    /// Set once the user starts adjusting the shaping grid, so the background LLM
    /// refine never yanks the selection out from under them.
    private var userShapedGrid = false

    // Debug / capability bench (the 🛠 screen)
    @Published public var showingDebug = false
    @Published public private(set) var runningApps: [RunningAppInfo] = []

    // Navigation routes
    @Published public var showingSettings = false
    @Published public var showingClear = false
    @Published public private(set) var clearList: [RunningAppInfo] = []

    /// Websites: "just these" vs "the open web" (only meaningful with a browser in the lane).
    @Published public var siteMode: SiteMode = .these

    /// A warm opener above the intent that varies per launch (sentence-case).
    public let intentLead = SessionViewModel.leads.randomElement() ?? "your intent is to"
    static let leads: [String] = [
        "your intent is to", "ok, so you’re going to", "the goal right now is to",
        "you’re here to", "you showed up to", "right now, you’re focusing on",
        "this session is for", "you’re choosing to", "let’s make space to", "what matters right now:",
    ]

    private let parser = HybridIntentParser()
    private let engine: SessionEngine
    private let store: StateStore?
    private var timer: Timer?

    public init(engine: SessionEngine = SessionEngine(), store: StateStore? = nil) {
        self.engine = engine
        self.store = store
        sync()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public convenience init() {
        let store = StateStore(url: StateStore.defaultURL())
        self.init(engine: SessionEngine(persisted: store.load()), store: store)
    }

    /// Single shared session, so the window, menu bar, and floating capsule
    /// all reflect the same state.
    public static let shared = SessionViewModel()

    /// Start a session: ask the on-device LLM to understand the intent + build a
    /// lane, with a timeout that falls back to rules so the gate never hangs.
    public func begin() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isPreparing else { return }
        justFinished = nil
        isPreparing = true

        let learned = engine.settings.learned
        let p = parser
        let prepared = await raceWithTimeout(2.0) { await p.prepare(text, learned: learned) }
            ?? Self.rulesFallback(text)

        var intent = prepared.0
        switch durationChoice {
        case .auto: break
        case .minutes(let m): intent.plannedDuration = TimeInterval(m * 60)
        case .open: intent.plannedDuration = nil
        }
        engine.setIntent(intent, plan: prepared.1)

        isPreparing = false
        draft = ""
        durationChoice = .auto
        persistAndSync()
    }

    static func rulesFallback(_ text: String) -> (Intent, Plan) {
        let rules = RuleBasedIntentParser()
        let intent = rules.parse(text)
        return (intent, rules.basePlan(for: intent))
    }

    /// Synchronous, rules-only start — for SwiftUI previews / snapshots (no LLM).
    public func beginPreview(_ text: String) {
        engine.setIntent(text)
        sync()
    }

    // MARK: - Inline shape (Screen-A "shaped this" float — AI-SHAPING S1)

    /// Recompute the inline lane for the current draft. Paints the rules+learned
    /// lane synchronously (instant, no spinner), then debounces a quiet LLM refine
    /// that only lands if the draft is unchanged and the user hasn't edited the
    /// picks. Call from `.onChange(of: vm.draft)`.
    public func refreshInline() {
        inlineRefineTask?.cancel()
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            inlineLane = nil; inlineApps = []; inlineSites = []; inlineUserEdited = false
            return
        }
        let learned = engine.settings.learned
        applyInline(HybridIntentParser.shapeInstant(text, learned: learned))
        inlineUserEdited = false

        let p = parser
        inlineRefineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)   // debounce keystrokes
            guard !Task.isCancelled, let self else { return }
            guard let refined = await raceWithTimeout(2.0, { await p.shape(text, learned: learned) }) else { return }
            guard self.draft.trimmingCharacters(in: .whitespaces) == text, !self.inlineUserEdited else { return }
            self.applyInline(refined)
        }
    }

    private func applyInline(_ lane: ShapedLane) {
        inlineLane = lane
        inlineApps = lane.plan.openFreely.filter { $0.type == .app }.compactMap(resolveInstalledApp)
        inlineSites = lane.plan.openFreely.filter { $0.type == .site }
    }

    /// Inline ＋/－: drop a pick without opening Screen B. Marks the lane user-edited
    /// so the background refine won't restore it.
    public func removeInlineApp(_ t: Target) {
        inlineUserEdited = true
        inlineApps.removeAll { TargetMatcher.matches($0, t) }
    }
    public func removeInlineSite(_ t: Target) {
        inlineUserEdited = true
        inlineSites.removeAll { TargetMatcher.matches($0, t) }
    }

    /// Start straight from the inline shape — the one-tap default. Commits the
    /// inline selection, learns from it (per-kind + per-intent), and begins the
    /// session, skipping Screen B entirely.
    public func startInline() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var intent = inlineLane?.intent else { return }
        switch durationChoice {
        case .auto: break
        case .minutes(let m): intent.plannedDuration = TimeInterval(m * 60)
        case .open: intent.plannedDuration = nil
        }
        learn(from: intent, finalApps: inlineApps, finalSites: inlineSites)
        engine.setIntent(intent, plan: Plan(openFreely: inlineApps + inlineSites, waits: []))
        enforcementEnabled = true
        inlineRefineTask?.cancel()
        draft = ""; inlineLane = nil; inlineApps = []; inlineSites = []; inlineUserEdited = false
        stage = .intent
        durationChoice = .auto
        persistAndSync()
        suspendStanding()
        applyClearOnStart()
    }

    // MARK: - Two-screen shaping (A: intent → B: shaping)

    /// Screen A "start intentful session →": go to B *instantly*. We build the
    /// rules+learned pre-pick synchronously (no LLM wait, no veil, no animation), then quietly
    /// upgrade the pre-pick with the on-device model — but only while the user
    /// hasn't started adjusting the grid, so it never feels like a flicker.
    public func shape() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let learned = engine.settings.learned
        let (intent, plan) = HybridIntentParser.prepareInstant(text, learned: learned)
        applyProposal(intent: intent, plan: plan)
        userShapedGrid = false
        stage = .shaping
        refineShaping(text, learned: learned)
    }

    /// Background pass: if the on-device model disagrees about the kind, refresh the
    /// app/site pre-pick — keeping the user's duration and any edits they've made.
    private func refineShaping(_ text: String, learned: [LearnedMapping]) {
        let p = parser
        Task { [weak self] in
            guard let refined = await raceWithTimeout(2.0, { await p.prepare(text, learned: learned) }),
                  let self else { return }
            guard self.stage == .shaping, !self.userShapedGrid else { return }
            self.applyProposal(intent: refined.0, plan: refined.1, setDuration: false)
        }
    }

    /// Sync rules-only shaping for previews/snapshots.
    public func shapePreview(_ text: String) {
        let (intent, plan) = Self.rulesFallback(text)
        applyProposal(intent: intent, plan: plan)
        stage = .shaping
    }

    private func applyProposal(intent: Intent, plan: Plan, setDuration: Bool = true) {
        shapingIntent = intent
        selectedApps = plan.openFreely.filter { $0.type == .app }.compactMap(resolveInstalledApp)
        selectedSites = plan.openFreely.filter { $0.type == .site }
        if setDuration {
            durationChoice = intent.plannedDuration.map { .minutes(Int($0 / 60)) } ?? .auto
        }
    }

    /// Map a proposed app (often name-only from the rules) to the REAL installed
    /// app target — with a bundle id (so it gets an icon + matches enforcement).
    /// Drops proposed apps the user doesn't actually have.
    private func resolveInstalledApp(_ t: Target) -> Target? {
        if t.bundleID != nil { return t }
        return installedApps.first { $0.name.caseInsensitiveCompare(t.name) == .orderedSame }
    }

    public func cancelShaping() { stage = .intent }

    /// Screen B "start intentful session →": commit the shaped lane + duration.
    public func start() {
        guard var intent = shapingIntent else { return }
        switch durationChoice {
        case .auto: break
        case .minutes(let m): intent.plannedDuration = TimeInterval(m * 60)
        case .open: intent.plannedDuration = nil
        }
        learn(from: intent)
        engine.setIntent(intent, plan: Plan(openFreely: selectedApps + selectedSites, waits: []))
        enforcementEnabled = true   // every session starts enforced — panic only suppresses the current one
        draft = ""
        stage = .intent
        durationChoice = .auto
        persistAndSync()
        suspendStanding()     // always-suspend apps go out of sight first — no asking
        applyClearOnStart()   // then close / suspend / ask about the rest
    }

    // MARK: - Clear-the-decks (the "Let's clear your space" step)

    /// Running, user-facing apps that are NOT part of this session and not always-allowed —
    /// the ones worth closing for a clean start. Excludes us, Finder, the lane, the safelist.
    public func offLaneRunningApps() -> [RunningAppInfo] {
        let mine = NSRunningApplication.current.processIdentifier
        let lane = Set(selectedApps.compactMap { $0.bundleID?.lowercased() })
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != mine }
            .filter { app in
                guard let bid = app.bundleIdentifier?.lowercased() else { return false }
                if bid == "com.apple.finder" || lane.contains(bid) { return false }
                let t = Target.app(bundleID: bid, name: app.localizedName ?? bid)
                // Skip the standing lists: safelist (stays open) and suspendList
                // (already auto-hidden by `suspendStanding()`), so the clear screen
                // only asks about apps that have no standing rule of their own.
                return !TargetMatcher.matches(t, anyOf: engine.settings.safelist)
                    && !TargetMatcher.matches(t, anyOf: engine.settings.suspendList)
            }
            .map { RunningAppInfo(id: $0.processIdentifier,
                                  name: $0.localizedName ?? $0.bundleIdentifier ?? "pid \($0.processIdentifier)",
                                  bundleID: $0.bundleIdentifier, isSelf: false) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Honor the "when you start" setting against the apps that are open right now.
    private func applyClearOnStart() {
        switch engine.settings.clearOnStart {
        case .nothing: break
        case .suspend: hideOthers()
        case .quit:    offLaneRunningApps().forEach { NSRunningApplication(processIdentifier: $0.id)?.terminate() }
        case .ask:
            let off = offLaneRunningApps()
            if !off.isEmpty { clearList = off; showingClear = true }
        }
    }

    /// Graceful quit one app from the clear screen (never force).
    public func closeClearApp(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.terminate()
        clearList.removeAll { $0.id == pid }
    }
    public func closeAllClear() {
        clearList.forEach { NSRunningApplication(processIdentifier: $0.id)?.terminate() }
        clearList = []
    }
    /// Skip the clear step (the user chose to leave them open).
    public func dismissClear() { showingClear = false; clearList = [] }

    /// Seed the clear list directly — snapshots / previews only.
    public func previewSeedClear(_ apps: [RunningAppInfo]) { clearList = apps }

    /// Teach the parser what this intent needs, from the user's final picks (net of
    /// the rules base). Writes BOTH keys via one path (AI-SHAPING §3): the per-kind
    /// mapping (so a brand-new intent of a known kind still starts warm) and the
    /// per-intent mapping `intent:<norm>` (so THIS exact intent gets sharper, and
    /// near-identical ones match it fuzzily next time).
    private func learn(from intent: Intent) {
        learn(from: intent, finalApps: selectedApps, finalSites: selectedSites)
    }

    private func learn(from intent: Intent, finalApps: [Target], finalSites: [Target]) {
        let base = RuleBasedIntentParser().basePlan(for: intent)
        let baseApps = base.openFreely.filter { $0.type == .app }.compactMap(resolveInstalledApp)
        let baseSites = base.openFreely.filter { $0.type == .site }
        let baseSet = baseApps + baseSites
        let finalSet = finalApps + finalSites
        let added = finalSet.filter { !TargetMatcher.matches($0, anyOf: baseSet) }
        let removed = baseSet.filter { !TargetMatcher.matches($0, anyOf: finalSet) }
        engine.setLearned(key: intent.kind.rawValue, allow: added, block: removed)
        engine.setLearned(key: LearnedMapping.intentKey(forSummary: intent.summary), allow: added, block: removed)
    }

    /// Hide every running app on the standing **suspend** list — their rule is
    /// "out of sight while I focus" (science: clear the cue). Runs at every session
    /// start regardless of the clear-on-start choice, since it's a per-app rule, not
    /// the global sweep. Reversible (`hide()`, never kill).
    private func suspendStanding() {
        let suspend = engine.settings.suspendList
        guard !suspend.isEmpty else { return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier else { continue }
            if TargetMatcher.matches(.app(bundleID: bid, name: app.localizedName ?? ""), anyOf: suspend) {
                app.hide()
            }
        }
    }

    /// Hide (reversible, no data loss) every app that isn't part of this session.
    private func hideOthers() {
        let keep = Set(selectedApps.compactMap { $0.bundleID?.lowercased() })
        let mine = Bundle.main.bundleIdentifier?.lowercased()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier?.lowercased() else { continue }
            if bid == mine || bid == "com.apple.finder" || keep.contains(bid) { continue }
            if TargetMatcher.matches(Target.app(bundleID: bid, name: ""), anyOf: engine.settings.safelist) { continue }
            app.hide()
        }
    }

    // MARK: - Settings surface (the ⚙ screen reads/writes engine.settings)

    /// True once any browser is in the lane — the gate for showing the websites section.
    public var laneHasBrowser: Bool { selectedApps.contains { AppCatalog.isBrowser($0) } }

    /// The standing always-allow set (joins every session), for the "… always on" line.
    public var alwaysOn: [Target] { engine.settings.safelist }
    public var alwaysOnSummary: String {
        let names = engine.settings.safelist.map(\.name).filter { !$0.isEmpty }
        guard names.count > 2 else { return names.joined(separator: ", ") + (names.isEmpty ? "" : " are always on") }
        let more = names.count - 2
        return "\(names[0]), \(names[1]) and \(more) other\(more == 1 ? "" : "s") are always on"
    }

    // The three standing lists (allow / suspend / block).
    public var safelist: [Target] { engine.settings.safelist }
    public var suspendList: [Target] { engine.settings.suspendList }
    public var blocklist: [Target] { engine.settings.kryptonite }
    /// Drop a target from whichever standing list it's in.
    public func removeFromStanding(_ target: Target) {
        engine.settings.safelist.removeAll { TargetMatcher.matches($0, target) }
        engine.settings.suspendList.removeAll { TargetMatcher.matches($0, target) }
        engine.settings.kryptonite.removeAll { TargetMatcher.matches($0, target) }
        persistAndSync()
    }

    /// Add a target to one standing list, ensuring it's only in that one (a tier
    /// move, not a duplicate across lists). Deduped via `TargetMatcher`, persisted.
    public func addToStanding(_ target: Target, tier: StandingTier) {
        removeFromStanding(target)   // also persists, but we sync again below — cheap and keeps lists exclusive
        switch tier {
        case .allow:   engine.settings.safelist.append(target)
        case .suspend: engine.settings.suspendList.append(target)
        case .block:   engine.settings.kryptonite.append(target)
        }
        persistAndSync()
    }

    /// The in-flow one-tap "🐇 always slow this down": promote an ordinary off-lane
    /// target into a standing rabbit-hole. From the next reach, `decide()` gives it
    /// the strong warm pause every session (never a wall). Reversible via
    /// `removeFromStanding`.
    public func alwaysBlock(_ target: Target) { addToStanding(target, tier: .block) }

    /// Clear-space "⋯ → make it a standing rule": add the app to a tier and get it
    /// out of the way now. `.allow` keeps it open (it's an essential); `.suspend` and
    /// `.block` (rabbit-hole) hide it. Either way it leaves the clear list, since it
    /// now has a standing rule and won't be asked about again.
    public func promoteClearApp(_ app: RunningAppInfo, to tier: StandingTier) {
        addToStanding(.app(bundleID: app.bundleID ?? "", name: app.name), tier: tier)
        if tier != .allow { NSRunningApplication(processIdentifier: app.id)?.hide() }
        clearList.removeAll { $0.id == app.id }
    }

    // Control settings (persisted via engine.settings).
    public var operatingMode: OperatingMode {
        get { engine.settings.operatingMode } set { engine.settings.operatingMode = newValue; persistAndSync() }
    }
    public var enforcementIntensity: EnforcementIntensity {
        get { engine.settings.enforcementIntensity } set { engine.settings.enforcementIntensity = newValue; persistAndSync() }
    }
    public var clearOnStartChoice: ClearOnStart {
        get { engine.settings.clearOnStart } set { engine.settings.clearOnStart = newValue; persistAndSync() }
    }

    // "What intentful remembers" — the learned per-kind picks.
    public var learnedMappings: [LearnedMapping] { engine.settings.learned }
    public func forgetLearned(key: String) { engine.setLearned(key: key, allow: [], block: []); persistAndSync() }

    // MARK: - Capability bench (the 🛠 debug screen)
    //
    // Designing toward "clear the decks" safely: graceful quit ONLY (like ⌘Q) so an
    // app can still prompt to save — never `forceTerminate()`. Nothing here fires
    // automatically; every quit is a deliberate tap on the debug screen.

    /// Snapshot the apps actually running right now (the user-facing, `.regular` ones).
    public func refreshRunningApps() {
        let mine = NSRunningApplication.current.processIdentifier
        runningApps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .map { app in
                RunningAppInfo(
                    id: app.processIdentifier,
                    name: app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)",
                    bundleID: app.bundleIdentifier,
                    isSelf: app.processIdentifier == mine
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Gracefully quit one app (never us, never a force-quit).
    public func closeApp(pid: pid_t) {
        guard pid != NSRunningApplication.current.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.terminate()
        scheduleRunningAppsRefresh()
    }

    /// Gracefully quit every other regular app — but keep intentful and Finder.
    public func closeAllExceptSelf() {
        let mine = NSRunningApplication.current.processIdentifier
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if app.processIdentifier == mine { continue }
            if app.bundleIdentifier?.lowercased() == "com.apple.finder" { continue }
            app.terminate()
        }
        scheduleRunningAppsRefresh()
    }

    /// Refresh now, then again shortly — `terminate()` is async, so the quitting
    /// app lingers in the first snapshot but is gone by the second.
    private func scheduleRunningAppsRefresh() {
        refreshRunningApps()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            self?.refreshRunningApps()
        }
    }

    public func recordDetour() { engine.recordDetour(); persistAndSync() }

    public func toggleApp(_ t: Target) {
        userShapedGrid = true
        if let i = selectedApps.firstIndex(where: { TargetMatcher.matches($0, t) }) { selectedApps.remove(at: i) }
        else { selectedApps.append(t) }
    }
    public func toggleSite(_ t: Target) {
        userShapedGrid = true
        if let i = selectedSites.firstIndex(where: { TargetMatcher.matches($0, t) }) { selectedSites.remove(at: i) }
        else { selectedSites.append(t) }
    }
    public func isAppSelected(_ t: Target) -> Bool { TargetMatcher.matches(t, anyOf: selectedApps) }
    public func isSiteSelected(_ t: Target) -> Bool { TargetMatcher.matches(t, anyOf: selectedSites) }
    public func addSite(_ host: String) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return }
        userShapedGrid = true
        let t = Target.site(host: h)
        if !isSiteSelected(t) { selectedSites.append(t) }
    }

    /// The most-recent *distinct* intents the user has actually finished, newest
    /// first — real "pick up where you left off" history (empty for a new user).
    public var recentSessions: [CompletedSession] {
        var seen = Set<String>(); var out: [CompletedSession] = []
        for s in engine.log.reversed() {
            let key = s.intentSummary.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            out.append(s)
            if out.count >= 3 { break }
        }
        return out
    }

    // MARK: - Favourites (the cultivated home shelf — "your day")

    /// The user's pinned "main moves", in saved order.
    public var favourites: [Favourite] { engine.settings.favourites }

    /// Recents for the home: the most-recent distinct intents you've finished that
    /// AREN'T already a pinned favourite — so "pick up where you left off" stays a
    /// distinct set, never echoing your shelf. Filters before the cap, so a pinned
    /// intent doesn't eat a recents slot.
    public var homeRecents: [CompletedSession] {
        let pinned = Set(engine.settings.favourites.map { Self.normalizeIntent($0.name) })
        var seen = Set<String>(); var out: [CompletedSession] = []
        for s in engine.log.reversed() {
            let key = Self.normalizeIntent(s.intentSummary)
            guard !key.isEmpty, !pinned.contains(key), seen.insert(key).inserted else { continue }
            out.append(s)
            if out.count >= 3 { break }
        }
        return out
    }

    /// A small palette of glyphs to pick from when making a favourite.
    public static let favouriteGlyphs = ["📥","✍️","🎯","🎨","💬","📚","📊","🧠","🌱","🛠","📞","🧾","🎧","🗓","🧪"]

    /// Banked credit for today: focused minutes from completed sessions whose intent
    /// matches this favourite. Additive — never a target. 0 ⇒ the row shows no number.
    public func minutesToday(for fav: Favourite) -> Int {
        let cal = Calendar.current
        let keys = Set([fav.name, fav.intentText].map(Self.normalizeIntent))
        return engine.log
            .filter { cal.isDateInToday($0.endedAt) && keys.contains(Self.normalizeIntent($0.intentSummary)) }
            .reduce(0) { $0 + $1.focusedMinutes }
    }
    private static func normalizeIntent(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func addFavourite(_ fav: Favourite) {
        engine.settings.favourites.append(fav)
        persistAndSync()
    }
    public func updateFavourite(_ fav: Favourite) {
        if let i = engine.settings.favourites.firstIndex(where: { $0.id == fav.id }) {
            engine.settings.favourites[i] = fav
        }
        persistAndSync()
    }
    public func removeFavourite(_ id: UUID) {
        engine.settings.favourites.removeAll { $0.id == id }
        persistAndSync()
    }

    /// Tap a favourite → start a session straight into its lane (no shaping detour).
    /// Mirrors `start()`'s session setup. Keeps the favourite's name as the intent
    /// summary so the banked-credit match is exact.
    public func startFavourite(_ fav: Favourite) {
        var intent = RuleBasedIntentParser().parse(fav.intentText.isEmpty ? fav.name : fav.intentText)
        intent.summary = fav.name
        let apps = fav.targets.filter { $0.type == .app }.compactMap(resolveInstalledApp)
        let sites = fav.targets.filter { $0.type == .site }
        engine.setIntent(intent, plan: Plan(openFreely: apps + sites, waits: []))
        enforcementEnabled = true
        draft = ""; stage = .intent; durationChoice = .auto
        persistAndSync()
        suspendStanding()
        applyClearOnStart()
    }

    /// Seed favourites directly — snapshots / previews only.
    public func previewSeedFavourites(_ favs: [Favourite]) { engine.settings.favourites = favs }

    /// Apps for the shaping grid: selected first, then the rest, deduped + capped.
    public var shapingGridApps: [Target] {
        var seen = Set<String>(); var out: [Target] = []
        for t in selectedApps + installedApps {
            let key = (t.bundleID ?? t.name).lowercased()
            if seen.insert(key).inserted { out.append(t) }
            if out.count >= 28 { break }
        }
        return out
    }
    public var shapingGridSites: [Target] {
        var seen = Set<String>(); var out: [Target] = []
        for t in selectedSites + commonSites where seen.insert(t.name.lowercased()).inserted { out.append(t) }
        return out
    }
    public var shapingCount: Int { selectedApps.count + selectedSites.count }

    /// The default picker set: pre-picked + currently-open + most-used, deduped + capped.
    public var shapingDefaultApps: [Target] {
        let running = AppCatalog.runningApps()
        let usage = engine.settings.appUsage
        let byUsage = installedApps.sorted { (usage[$0.bundleID ?? ""] ?? 0) > (usage[$1.bundleID ?? ""] ?? 0) }
        var seen = Set<String>(); var out: [Target] = []
        for t in selectedApps + running + byUsage {
            let key = (t.bundleID ?? t.name).lowercased()
            if seen.insert(key).inserted { out.append(t) }
            if out.count >= 14 { break }
        }
        return out
    }

    /// Instant substring filter over every installed app.
    public func shapingSearchResults(_ query: String) -> [Target] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return shapingDefaultApps }
        return installedApps.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(35).map { $0 }
    }

    public func done() { justFinished = engine.finish(); persistAndSync() }
    /// "cancel" on the island — didn't achieve the intent; stop without recording it.
    public func cancel() { engine.cancel(); justFinished = nil; persistAndSync() }
    public func extend() { engine.extend(); persistAndSync() }
    public func takeBreak() { engine.takeBreak(); persistAndSync() }
    public func endBreakNow() { engine.endBreak(); persistAndSync() }
    public func dismissDone() { justFinished = nil; sync() }

    public var consistency: Consistency { engine.consistency() }

    // MARK: - Lane (for the allowed-list UI)

    public var openFreely: [Target] { engine.session.plan?.openFreely ?? [] }
    public func allow(_ target: Target, remember: Bool = false) { engine.allow(target, remember: remember); persistAndSync() }
    public func disallow(_ target: Target) { engine.disallow(target); persistAndSync() }

    /// Contained indulgence — the "ok, you're having the snack; let's contain it,
    /// not spiral" path (option 2 on the block notice). STILL EVALUATING: the 5-min
    /// window, the auto re-park, and the 3×-in-a-row follow-up are open questions.
    /// v1: count it honestly as a detour, open it for a capped window, then re-park.
    public func indulge(_ target: Target, minutes: Int = 5) {
        engine.recordDetour()        // honest: a lapse, counted — no shame, just truth
        engine.allow(target)         // open it, for a contained window
        persistAndSync()
        let t = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.repark(target) }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    /// After the contained window, quietly re-park the app (re-block + hide).
    private func repark(_ target: Target) {
        engine.blockForSession(target)
        persistAndSync()
        if let bid = target.bundleID,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
            app.hide()
        }
    }

    /// Launch an in-lane target from the "open freely" list: bring the app to
    /// the front (or open the site in the default browser). It's already allowed,
    /// so this is a no-friction one-tap shortcut into your lane.
    public func open(_ target: Target) {
        switch target.type {
        case .app:
            // Resolve by bundle id, falling back to the display name so name-only
            // lane targets (older sessions, model-proposed apps) still launch.
            guard let bundleID = target.bundleID ?? AppCatalog.bundleID(forName: target.name),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
        case .site:
            let host = target.name
            guard !host.isEmpty,
                  let url = URL(string: host.contains("://") ? host : "https://\(host)") else { return }
            NSWorkspace.shared.open(url)
        }
    }
    public lazy var installedApps: [Target] = AppCatalog.installed(limit: 300)
    public var commonSites: [Target] { SiteCatalog.common }

    // MARK: - Enforcement (app-activation friction; default off)

    public func disableEnforcement() { enforcementEnabled = false }
    public func bumpUsage(_ bundleID: String) { engine.bumpUsage(bundleID) }

    /// nil = let it open (enforcement off, not focusing, or in-lane). Otherwise
    /// the friction delay + whether it's a kryptonite-strength pause.
    public func frictionCheck(_ target: Target) -> Friction? {
        guard enforcementEnabled, phase == .focusing || phase == .expired else { return nil }
        let decision = engine.decide(target)
        let present: Friction
        switch decision {
        case .open: return nil
        case .wait(let seconds): present = .pause(seconds: Int(seconds), strong: seconds >= engine.settings.kryptoniteDelay)
        case .block: present = .hold
        }
        // Dev guard: only armed targets actually disrupt; the rest are shadow-logged, never acted on.
        if devGuardArmed && !isArmed(target) {
            recordShadow(target, decision)
            return nil
        }
        return present
    }

    // MARK: - Dev enforcement guard (blast-radius limiter — see DevGuard.swift)

    /// The only targets enforcement is allowed to actually disrupt while we build
    /// the disruptive actuator. Seeded with a deliberately tiny, safe-to-block set.
    public static let devArmedDefault: [Target] = [
        .app(bundleID: "com.apple.Preview", name: "Preview"),
        .app(bundleID: "com.apple.iCal", name: "Calendar"),
        .app(bundleID: "com.valvesoftware.steam", name: "Steam"),
        Target(type: .site, name: "youtube.com"),
        Target(type: .site, name: "instagram.com"),
        Target(type: .site, name: "x.com"),
    ]

    public func isArmed(_ target: Target) -> Bool { TargetMatcher.matches(target, anyOf: armedTargets) }

    /// Arm or disarm a target (debug screen). Disarming just stops it disrupting —
    /// it'll show up shadow-logged again next time it's reached.
    public func setArmed(_ target: Target, _ armed: Bool) {
        armedTargets.removeAll { TargetMatcher.matches($0, target) }
        if armed { armedTargets.append(target) }
    }

    /// Promote a shadow-logged target to armed (the "arm" button), so it actually
    /// gets enforced next time — for testing the real behaviour on one app.
    public func armFromShadow(_ e: ShadowEvent) {
        let t: Target = e.isSite ? Target(type: .site, name: e.name)
                                 : .app(bundleID: e.id.contains(".") ? e.id : "", name: e.name)
        if !isArmed(t) { armedTargets.append(t) }
        shadowLog.removeAll { $0.id == e.id }
    }

    public func clearShadowLog() { shadowLog.removeAll() }

    /// Seed the shadow log directly — snapshots / previews only.
    public func previewSeedShadow(_ events: [ShadowEvent]) { shadowLog = events }

    /// Record (deduped + counted) that enforcement *would* have fired here. Keyed by
    /// bundle id (else normalized name), so a busy app is one row with a count — no spam.
    private func recordShadow(_ target: Target, _ decision: AccessDecision) {
        let key = target.bundleID?.lowercased() ?? target.name.lowercased()
        let kind = decision == .block ? "block" : "pause"
        if let i = shadowLog.firstIndex(where: { $0.id == key }) {
            shadowLog[i].count += 1
            shadowLog[i].lastSeen = Date()
            shadowLog[i].kind = kind
        } else {
            shadowLog.insert(ShadowEvent(id: key, name: target.name, kind: kind,
                                         isSite: target.type == .site, count: 1, lastSeen: Date()), at: 0)
        }
    }

    // MARK: - Duration (the smart rail)

    public var parsedMinutes: Int? {
        RuleBasedIntentParser().parse(draft).plannedDuration.map { Int($0 / 60) }
    }
    public var effectiveMinutes: Int? {
        switch durationChoice {
        case .auto: return parsedMinutes
        case .minutes(let m): return m
        case .open: return nil
        }
    }
    public var durationFromText: Bool { durationChoice == .auto && parsedMinutes != nil }

    public var breakRemainingLabel: String {
        let r = max(0, Int(breakRemaining))
        return String(format: "%d:%02d", r / 60, r % 60)
    }

    /// The one place that decides how session time is shown everywhere (menu bar +
    /// capsule): time LEFT for a timeboxed session (counts down), time SPENT for an
    /// open-ended one (counts up). Always carries the "m" unit.
    public var timeLabel: String {
        guard let t = totalMinutes, t > 0 else { return "\(Int(elapsed / 60))m" }   // open-ended → spent
        let left = max(0, Int(ceil((Double(t) * 60 - elapsed) / 60)))
        return "\(left)m"                                                            // timeboxed → left
    }

    /// The always-there menu-bar item shows only time (the monochrome circle is the
    /// brand) — no intent string, which can run long. Empty when idle = just the dot.
    public var menuBarTitle: String {
        switch phase {
        case .focusing, .expired: return timeLabel
        case .onBreak: return breakRemainingLabel
        case .idle: return ""
        }
    }

    public var focusTimeLabel: String {
        let e = Int(elapsed / 60)
        if let t = totalMinutes { return "\(e) of \(t) min" }
        return "\(e) min elapsed"
    }

    private func tick() { engine.refresh(); sync() }
    private func persistAndSync() { try? store?.save(engine.snapshot()); sync() }

    private func sync() {
        let s = engine.session
        phase = s.phase
        intentSummary = s.intent?.summary ?? ""
        totalMinutes = s.intent?.plannedDuration.map { Int($0 / 60) }
        elapsed = s.startedAt.map { max(0, Date().timeIntervalSince($0)) } ?? 0
        breakRemaining = s.breakEndsAt.map { max(0, $0.timeIntervalSinceNow) } ?? 0
        syncLane()
    }

    // MARK: - Browser lane (Phase E1 — drives web-ext via lane.json + intentful-bridge)

    // The site dev-guard armed set (ADR-0003): the ONLY sites the browser layer may block
    // while developing. youtube deferred (its Google-SSO redirect hop breaks the dev's login).
    private static let webArmedSites = ["x.com", "instagram.com", "facebook.com"]
    private static let webAuthAllow = ["accounts.", "login.", "auth.", "oauth", "sso.", "signin."]
    private static let heartbeatInterval: TimeInterval = 15   // re-stamp the lane this often while focusing
    private var lastLaneKey: String?
    private var lastHeartbeatAt: Date?

    /// Mirror the engine's site verdicts to lane.json (read by `intentful-bridge`, rendered by
    /// the extension). Only the armed set is eligible. Writes on change — or every
    /// `heartbeatInterval` while focusing to refresh the liveness stamp, so if the app dies the
    /// bridge's TTL lifts blocking (never-stuck). The engine decides — we just serialize.
    private func syncLane() {
        let focusing = (phase == .focusing || phase == .expired)
        let block = focusing
            ? Self.webArmedSites.filter { engine.decide(.site(host: $0)) != .open }
            : []
        let key = "\(focusing)|\(intentSummary)|\(block.joined(separator: ","))"
        let now = Date()
        let refresh = focusing && (lastHeartbeatAt.map { now.timeIntervalSince($0) >= Self.heartbeatInterval } ?? true)
        guard key != lastLaneKey || refresh else { return }
        lastLaneKey = key
        lastHeartbeatAt = now
        LaneFile.write(focusing: focusing, block: block, authAllow: Self.webAuthAllow,
                       intent: focusing ? intentSummary : "", heartbeat: now.timeIntervalSince1970)
    }
}

/// How the gate's duration was chosen.
public enum DurationChoice: Equatable {
    case auto              // use whatever we parsed from the sentence (or open-ended)
    case minutes(Int)      // an explicit chip tap
    case open              // explicit open-ended (∞)
}

/// The two-screen gate flow: A (name it) → B (shape it).
public enum GateStage { case intent, shaping }

/// Which standing list a rule belongs to. `block` = your rabbit-holes (the strong
/// warm pause), `allow` = essentials (safelist), `suspend` = auto-hide list.
public enum StandingTier: String, Sendable, CaseIterable, Identifiable {
    case allow, suspend, block
    public var id: String { rawValue }
}

/// Websites scope on the shaping screen: only the chosen sites, or the whole web
/// (your always-block list still waits underneath either way).
public enum SiteMode: String, Sendable { case these, web }

/// One currently-running app, as shown on the capability debug screen.
public struct RunningAppInfo: Identifiable, Equatable, Sendable {
    public let id: pid_t
    public let name: String
    public let bundleID: String?
    public let isSelf: Bool
    public init(id: pid_t, name: String, bundleID: String?, isSelf: Bool) {
        self.id = id; self.name = name; self.bundleID = bundleID; self.isSelf = isSelf
    }
}

/// Run `op`, but give up after `seconds` and return nil so the caller can fall back.
private func raceWithTimeout<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await op() }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil
        }
        let result = await group.next() ?? nil
        group.cancelAll()
        return result
    }
}
