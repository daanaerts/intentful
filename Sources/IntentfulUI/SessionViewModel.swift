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
    /// Transient: a new thread wants to spawn mid-session — the island offers "now / later"
    /// (MCP-GATE Phase 1). Single slot like `islandBlock`; `.blocking` wins ties. Runtime-only.
    @Published public var islandFork: IslandFork?
    @Published public var durationChoice: DurationChoice = .auto
    /// Friction runs whenever you're in a session — no manual toggle to forget. The
    /// dev guard (armed set) bounds it, not an on/off switch. Panic drops it for the
    /// current session; the next `start()` re-arms.
    @Published public var enforcementEnabled = true

    // Dev enforcement guard (see DevGuard.swift): when ARMED, only armed targets actually get
    // friction/block; the rest are shadow-logged. It was a blast-radius limiter for building the
    // actuator (ADR-0003).
    // OFF by decision (2026-06-30, ADR-0019 amendment): testing showed the guard made the user's
    // REAL curated block list inert (only the dev-armed subset bit). Disarmed until further notice
    // — the block list AND the gray friction enforce for real, for every target. The 🛠 debug
    // toggle still flips it live; set back to `true` to restore the bounded set.
    @Published public var devGuardArmed = false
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
    /// Set when the current draft came from a recall (a user-pinned past lane), so its
    /// start is NOT logged as a prediction — it's a restore, not a guess the algorithm
    /// made, and would otherwise pollute the replay metrics (Rung 4). Cleared on the next
    /// real keystroke (`refreshInline`).
    private var recalledDraft = false
    /// A kept idea staged into the command field (via recall or "make it today's focus").
    /// It graduates (resolves) only when a session actually STARTS from it — so bailing
    /// out leaves it `.kept` and it returns at a seam (no optimistic loss; MCP-GATE M2/m2).
    private var pendingKept: UUID?

    /// Set once the user starts adjusting the shaping grid, so the background LLM
    /// refine never yanks the selection out from under them.
    private var userShapedGrid = false

    /// The last shaped lane shown on Screen B (carries source/confidence + the
    /// predicted plan) — captured so a started session can be logged with what we
    /// actually predicted vs what the user confirmed (Rung 4). The inline path uses
    /// `inlineLane` for the same purpose.
    private var shapingLane: ShapedLane? = nil

    // Debug / capability bench (the 🛠 screen)
    @Published public var showingDebug = false
    @Published public private(set) var runningApps: [RunningAppInfo] = []

    // Navigation routes
    @Published public var showingSettings = false
    @Published public var showingClear = false
    @Published public private(set) var clearList: [RunningAppInfo] = []
    /// Clear-space close lifecycle (so we never *naively* assume an app closed): a pid we asked
    /// to quit is `clearClosing` until we confirm it actually terminated (then it leaves the
    /// list) — or, if it's still running after a grace window (it put up an unsaved-changes
    /// dialog or refused), it becomes `clearStuck` and stays in the list, honestly marked.
    @Published public private(set) var clearClosing: Set<pid_t> = []
    @Published public private(set) var clearStuck: Set<pid_t> = []

    // Home command-field routing (ADR-0014). The menu-bar `Commands` set these; the
    // Home view observes them and opens the matching affordance, then resets to nil.
    @Published public var pendingHomeCommand: HomeCommand?
    /// The ⌘/ keyboard cheat-sheet overlay.
    @Published public var showCheatSheet = false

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
    private var terminationObserver: NSObjectProtocol?

    public init(engine: SessionEngine = SessionEngine(), store: StateStore? = nil) {
        self.engine = engine
        self.store = store
        sync()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        observeTerminations()   // confirm clear-space quits actually happened (never assume)
        warmUsageCandidates()   // precompute the cold-start prior off-main, before the first keystroke
    }

    /// Watch for any app actually terminating, so the clear screen reflects reality: when a
    /// pid we asked to close finally quits, drop its row and its closing/stuck flags. This is
    /// the truth signal that replaces the old "terminate() then immediately remove" assumption.
    private func observeTerminations() {
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                self.clearList.removeAll { $0.id == pid }
                self.clearClosing.remove(pid)
                self.clearStuck.remove(pid)
            }
        }
    }

    deinit {
        if let terminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver)
        }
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
        let cands = usageCandidates
        let p = parser
        let prepared = await raceWithTimeout(2.0) { await p.prepare(text, learned: learned, usageCandidates: cands) }
            ?? HybridIntentParser.prepareInstant(text, learned: learned, usageCandidates: cands)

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
        recalledDraft = false   // a real keystroke: no longer a pure recall (recall re-sets it after)
        pendingKept = nil       // editing away from a staged kept idea un-stages it (recall re-sets after)
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            inlineLane = nil; inlineApps = []; inlineSites = []; inlineUserEdited = false
            return
        }
        let learned = engine.settings.learned
        let cands = usageCandidates
        applyInline(HybridIntentParser.shapeInstant(text, learned: learned, usageCandidates: cands))
        inlineUserEdited = false

        let p = parser
        inlineRefineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)   // debounce keystrokes
            guard !Task.isCancelled, let self else { return }
            guard let refined = await raceWithTimeout(2.0, { await p.shape(text, learned: learned, usageCandidates: cands) }) else { return }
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
        // A recalled lane is a restore, not a prediction — pass nil so it isn't logged.
        recordSessionStart(predicted: recalledDraft ? nil : inlineLane, confirmed: inlineApps + inlineSites, intent: intent)
        engine.setIntent(intent, plan: Plan(openFreely: inlineApps + inlineSites, waits: []))
        // A kept idea staged into the field now graduates — it became a real focus, so it
        // resolves out of the kept store (no longer resurfaces). Only on a genuine start.
        if let k = pendingKept { engine.resolveKept(id: k, to: .graduated, note: "→ became a focus") }
        enforcementEnabled = true
        inlineRefineTask?.cancel()
        draft = ""; inlineLane = nil; inlineApps = []; inlineSites = []; inlineUserEdited = false; recalledDraft = false; pendingKept = nil
        stage = .intent
        durationChoice = .auto
        persistAndSync()
        applyClearOnStart()
    }

    // MARK: - Omni-add (the ＋ / ⌘K path) + the command field's duration & recall

    /// Add an app to the inline lane from the omni-add type-ahead. Marks the lane
    /// user-edited so the background refine won't restore the old set. Deduped.
    public func addInlineApp(_ t: Target) {
        let resolved = resolveInstalledApp(t) ?? t
        guard !TargetMatcher.matches(resolved, anyOf: inlineApps) else { return }
        inlineUserEdited = true
        inlineApps.append(resolved)
    }
    /// Add a site (a catalog pick) to the inline lane. Deduped.
    public func addInlineSite(_ t: Target) {
        guard t.type == .site, !TargetMatcher.matches(t, anyOf: inlineSites) else { return }
        inlineUserEdited = true
        inlineSites.append(t)
    }
    /// Add a typed host (the "press ↵ to add as a site" fallback) to the inline lane.
    public func addInlineSite(host: String) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return }
        addInlineSite(.site(host: h))
    }

    /// Unified omni-add type-ahead over installed apps + common sites — apps first
    /// (real icons, ADR-0005), then sites (the globe). An empty query returns a small
    /// default set; already-added picks are filtered out so they never reappear.
    public func omniResults(_ query: String, limit: Int = 7) -> [Target] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let apps = q.isEmpty ? Array(installedApps.prefix(6))
                             : installedApps.filter { $0.name.lowercased().contains(q) }
        let sites = q.isEmpty ? Array(commonSites.prefix(6))
                              : commonSites.filter { $0.name.lowercased().contains(q) }
        let appsFresh = apps.filter { !TargetMatcher.matches($0, anyOf: inlineApps) }.prefix(5)
        let sitesFresh = sites.filter { !TargetMatcher.matches($0, anyOf: inlineSites) }.prefix(5)
        return Array((Array(appsFresh) + Array(sitesFresh)).prefix(limit))
    }

    /// The effective length shown on the inline lane's duration chip — the user's
    /// explicit choice if they set one, otherwise the lane's own planned length.
    public var inlineDurationMinutes: Int? {
        switch durationChoice {
        case .minutes(let m): return m
        case .open: return nil
        case .auto: return inlineLane?.intent.plannedDuration.map { Int($0 / 60) }
        }
    }
    public var inlineDurationLabel: String {
        inlineDurationMinutes.map { "\($0) min" } ?? "open-ended"
    }

    /// Past intents matching `query` for the command field's recall autocomplete —
    /// saved favourites first, then finished sessions (recall, not a browsable shelf).
    /// An empty query returns the most-recent set (the ⌘R / ↓-in-empty affordance);
    /// otherwise it filters by substring and never echoes the exact draft back.
    public func recallItems(_ query: String, limit: Int = 5) -> [RecallItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [RecallItem] = []
        for f in engine.settings.favourites {
            out.append(RecallItem(id: "fav:" + f.id.uuidString, text: f.name,
                                  saved: true, targets: f.targets))
        }
        for s in homeRecents {
            out.append(RecallItem(id: "recent:" + s.intentSummary.lowercased(), text: s.intentSummary,
                                  saved: false, targets: s.targets))
        }
        // The next-start resurface seam (MCP-GATE Phase 2): ideas you kept come back as
        // gentle candidates — "earlier you wanted to {summary}". Trust is built by return.
        for idea in engine.openKept().prefix(3) {
            out.append(RecallItem(id: "kept:" + idea.id.uuidString, text: idea.summary,
                                  saved: false, kept: true, targets: []))
        }
        return Array(out.filter {
            let t = $0.text.lowercased()
            return t != q && (q.isEmpty || t.contains(q))
        }.prefix(limit))
    }

    /// Recall a past intent into the command field: set the draft, re-derive the
    /// inline lane (LearnedLookup lands the EXACT learned lane for a known intent —
    /// ADR-0010, not a fresh guess), then pin its saved targets so the background
    /// refine can't yank them out from under the user.
    public func recall(_ item: RecallItem) {
        draft = item.text
        refreshInline()
        if !item.targets.isEmpty {
            // Recorded session targets are the *finalized* lane, which merges in the
            // always-allowed safelist (SessionEngine.finalize). Those are always-on, not
            // session picks — strip them so recall shows only the chosen apps/sites,
            // matching how a fresh inline shape looks (never echoes the safelist).
            let chosen = item.targets.filter { !TargetMatcher.matches($0, anyOf: engine.settings.safelist) }
            inlineApps = chosen.filter { $0.type == .app }.compactMap(resolveInstalledApp)
            inlineSites = chosen.filter { $0.type == .site }
            inlineUserEdited = true
        }
        recalledDraft = true   // a restore, not a prediction — don't log this start (Rung 4)
        // A kept idea picked from recall stages for graduation-on-start (not now — picking
        // ≠ acting; it resolves only if a session actually starts from it). MCP-GATE M2.
        if item.kept, item.id.hasPrefix("kept:"),
           let id = UUID(uuidString: String(item.id.dropFirst("kept:".count))) {
            pendingKept = id
        }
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
        let lane = HybridIntentParser.shapeInstant(text, learned: learned, usageCandidates: usageCandidates)
        shapingLane = lane
        applyProposal(intent: lane.intent, plan: lane.plan)
        userShapedGrid = false
        stage = .shaping
        refineShaping(text, learned: learned)
    }

    /// Background pass: if the on-device model disagrees about the kind, refresh the
    /// app/site pre-pick — keeping the user's duration and any edits they've made.
    private func refineShaping(_ text: String, learned: [LearnedMapping]) {
        let p = parser
        let cands = usageCandidates
        Task { [weak self] in
            guard let refined = await raceWithTimeout(2.0, { await p.shape(text, learned: learned, usageCandidates: cands) }),
                  let self else { return }
            guard self.stage == .shaping, !self.userShapedGrid else { return }
            self.shapingLane = refined
            self.applyProposal(intent: refined.intent, plan: refined.plan, setDuration: false)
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
        recordSessionStart(predicted: shapingLane, confirmed: selectedApps + selectedSites, intent: intent)
        engine.setIntent(intent, plan: Plan(openFreely: selectedApps + selectedSites, waits: []))
        enforcementEnabled = true   // every session starts enforced — panic only suppresses the current one
        draft = ""
        stage = .intent
        durationChoice = .auto
        shapingLane = nil
        persistAndSync()
        applyClearOnStart()   // close / suspend / ask about the apps open right now
    }

    // MARK: - Clear-the-decks (the "Let's clear your space" step)

    /// Running, user-facing apps that are NOT part of this session and not always-allowed —
    /// the ones worth closing for a clean start. Excludes us, Finder, the lane, the safelist.
    public func offLaneRunningApps() -> [RunningAppInfo] {
        let mine = NSRunningApplication.current.processIdentifier
        // The committed session plan is the source of truth for what's in the lane —
        // works for both start paths (Screen B's `selectedApps` and Home's `inlineApps`),
        // and is matched via TargetMatcher, never raw bundle-id ==.
        let lane = engine.session.plan?.openFreely ?? []
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != mine }
            .filter { app in
                guard let bid = app.bundleIdentifier?.lowercased() else { return false }
                if bid == "com.apple.finder" { return false }
                let t = Target.app(bundleID: bid, name: app.localizedName ?? bid)
                if TargetMatcher.matches(t, anyOf: lane) { return false }
                // Skip the always-allow list (those stay open), so the clear screen only
                // asks about apps that have no standing rule of their own.
                return !TargetMatcher.matches(t, anyOf: engine.settings.safelist)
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

    /// Graceful quit one app from the clear screen (never force) — and don't assume it worked.
    /// `terminate()` is graceful (⌘Q-style): an app with unsaved changes puts up a save dialog
    /// and *stays running*. So we mark it closing, bring it forward so its dialog is visible +
    /// actionable (the watcher's triage-suppression keeps us from re-parking it), and only
    /// remove the row once it actually terminates (the observer) — or mark it stuck if it lingers.
    public func closeClearApp(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            clearList.removeAll { $0.id == pid }; return
        }
        clearStuck.remove(pid)
        clearClosing.insert(pid)
        app.activate()        // surface its save prompt (if any) so the user can decide
        app.terminate()       // graceful — can still prompt to save
        confirmClosed(pid: pid)
    }
    /// Close every remaining app. Graceful (never force); each is confirmed independently — the
    /// ones that prompt to save stay, marked, instead of being wrongly dropped from the list.
    public func closeAllClear() {
        for app in clearList where !clearClosing.contains(app.id) {
            guard let running = NSRunningApplication(processIdentifier: app.id) else { continue }
            clearStuck.remove(app.id)
            clearClosing.insert(app.id)
            running.terminate()   // no activate() here — a "close all" shouldn't yank each app forward
            confirmClosed(pid: app.id)
        }
    }

    /// After a grace window, confirm the quit actually happened. If the app is gone, the
    /// terminate observer already dropped its row; if it's still running, it's almost certainly
    /// holding a save dialog (or refused) — mark it `clearStuck` and keep it in the list, honest.
    private func confirmClosed(pid: pid_t, after seconds: Double = 4) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, self.clearClosing.contains(pid) else { return }   // observer may have cleared it
            self.clearClosing.remove(pid)
            let app = NSRunningApplication(processIdentifier: pid)
            if app == nil || app?.isTerminated == true {
                self.clearList.removeAll { $0.id == pid }
            } else {
                self.clearStuck.insert(pid)
            }
        }
    }

    /// True while the clear screen is up AND this app is one we're triaging — so the activation
    /// watcher leaves it alone (lets the user bring it forward to save + quit it). Read by
    /// `AppActivationWatcher.handle()`.
    public func isClearTriaging(_ bundleID: String) -> Bool {
        guard showingClear else { return false }
        let b = bundleID.lowercased()
        return clearList.contains { $0.bundleID?.lowercased() == b }
    }

    /// Skip the clear step (the user chose to leave them open).
    public func dismissClear() { showingClear = false; clearList = []; clearClosing = []; clearStuck = [] }

    /// Step back from the clear screen to re-aim the intent. The session was started
    /// a beat ago, but the user wants to redefine it — so restore the editable intent
    /// (the text AND the duration) into the command field, cancel the session (nothing
    /// was achieved, so nothing is logged as done), and repaint screen 1 so name +
    /// duration are editable again. Reads `engine.session.intent` so it works for the
    /// inline path too (where `shapingIntent` is nil), not just Screen B.
    public func changeIntent() {
        let started = engine.session.intent ?? shapingIntent
        showingClear = false
        clearList = []; clearClosing = []; clearStuck = []
        engine.cancel()
        if let started {
            draft = started.rawText
            durationChoice = started.plannedDuration.map { .minutes(Int($0 / 60)) } ?? .auto
            refreshInline()   // repaint the inline lane (apps + duration chip) so it's editable
        }
        stage = .intent
        persistAndSync()
    }

    /// Clear-space "add to this session": this app IS part of what I'm doing — open it
    /// for the rest of THIS session (no standing rule), and drop it from the clear list.
    public func addClearAppToSession(_ app: RunningAppInfo) {
        engine.allow(.app(bundleID: app.bundleID ?? "", name: app.name))
        persistAndSync()
        clearList.removeAll { $0.id == app.id }
        clearClosing.remove(app.id); clearStuck.remove(app.id)
    }

    /// Seed the clear list directly — snapshots / previews only. `stuck`/`closing` seed the
    /// per-row lifecycle states so those variants can be snapshotted.
    public func previewSeedClear(_ apps: [RunningAppInfo], stuck: [pid_t] = [], closing: [pid_t] = []) {
        clearList = apps; clearStuck = Set(stuck); clearClosing = Set(closing)
    }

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

    // MARK: - Private replay log (Rung 4)

    /// Record one shaped session start: what we predicted (the lane we showed) vs what
    /// the user confirmed (their final picks), plus which layer placed it. On-device,
    /// never transmitted; it's the measurement spine that makes the method improvable on
    /// real data (STRATEGY §"Loop 2"). Only the genuine prediction paths log — favourite
    /// / recall starts are user-pinned, not predictions, so they pass `lane: nil` and are
    /// skipped (they'd otherwise inflate the "zero edits" rate).
    private func recordSessionStart(predicted lane: ShapedLane?, confirmed: [Target], intent: Intent) {
        guard let lane else { return }
        // Log the lane as it was SHOWN, not the raw plan: the picker resolves apps through
        // `resolveInstalledApp` (dropping ones the user doesn't have), so mirror that here —
        // otherwise a base-table app the user lacks would log as a "predicted" pick that was
        // never on screen, and replay would score it as a correction the user never made.
        let predictedApps = lane.plan.openFreely.filter { $0.type == .app }.compactMap(resolveInstalledApp)
        let predictedSites = lane.plan.openFreely.filter { $0.type != .app }
        engine.logSessionStart(
            rawUtterance: intent.rawText,
            summary: intent.summary,
            kind: intent.kind,
            source: lane.source,
            confidence: lane.confidence,
            predicted: predictedApps + predictedSites,
            confirmed: confirmed)
    }

    /// How many sessions the private log holds (for the debug export affordance).
    public var sessionLogCount: Int { engine.sessionLog.count }

    /// Dump the private replay log as JSON in the shape eval/personalization/replay.py
    /// consumes, written to ~/Downloads (falling back to a temp dir). Returns the file
    /// URL so the caller can reveal it in Finder. A manual, local-only action — nothing
    /// leaves the device unless the user shares the file themselves.
    @discardableResult
    public func exportSessionLog() -> URL? {
        let export = SessionLogExport(exportedAt: Date(), entries: engine.sessionLog)
        guard let data = try? export.json() else { return nil }
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("intentful-sessionlog.json")
        do { try data.write(to: url, options: .atomic); return url } catch { return nil }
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

    // The two standing lists (allow / block — ADR-0017).
    public var safelist: [Target] { engine.settings.safelist }
    public var blocklist: [Target] { engine.settings.kryptonite }
    /// Drop a target from whichever standing list it's in.
    public func removeFromStanding(_ target: Target) {
        engine.settings.safelist.removeAll { TargetMatcher.matches($0, target) }
        engine.settings.kryptonite.removeAll { TargetMatcher.matches($0, target) }
        persistAndSync()
    }

    /// Add a target to one standing list, ensuring it's only in that one (a tier
    /// move, not a duplicate across lists). Deduped via `TargetMatcher`, persisted.
    public func addToStanding(_ target: Target, tier: StandingTier) {
        removeFromStanding(target)   // also persists, but we sync again below — cheap and keeps lists exclusive
        switch tier {
        case .allow:   engine.settings.safelist.append(target)
        case .block:   engine.settings.kryptonite.append(target)
        }
        persistAndSync()
    }

    /// The in-flow one-tap "block this": promote an ordinary off-lane target onto the
    /// standing block list. From the next reach, `decide()` walls it for the whole
    /// session (ADR-0017). Reversible via `removeFromStanding`.
    public func alwaysBlock(_ target: Target) { addToStanding(target, tier: .block) }

    /// Clear-space "⋯ → make it a standing rule": add the app to a tier and get it
    /// out of the way now. `.allow` keeps it open (it's an essential); `.block` hides
    /// it. Either way it leaves the clear list, since it now has a standing rule.
    public func promoteClearApp(_ app: RunningAppInfo, to tier: StandingTier) {
        addToStanding(.app(bundleID: app.bundleID ?? "", name: app.name), tier: tier)
        if tier != .allow { NSRunningApplication(processIdentifier: app.id)?.hide() }
        clearList.removeAll { $0.id == app.id }
        clearClosing.remove(app.id); clearStuck.remove(app.id)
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

    public func done() {
        // Capture THIS session's kept count before finish() clears startedAt — the
        // done-screen seam should say "you kept" about this session, not the lifetime
        // open set (MCP-GATE M3).
        lastSessionKeptCount = keptThisSession().count
        justFinished = engine.finish()
        persistAndSync()
    }
    /// "cancel" on the island — didn't achieve the intent; stop without recording it.
    public func cancel() { engine.cancel(); justFinished = nil; persistAndSync() }
    public func extend() { engine.extend(); persistAndSync() }
    public func takeBreak() { engine.takeBreak(); persistAndSync() }
    public func endBreakNow() { engine.endBreak(); persistAndSync() }

    // MARK: - Spawn fork + kept ideas (MCP-GATE Phase 1 + 2: park the good)

    private var forkTimer: Timer?
    /// The alignment-log entry (by callId) the current fork is about, so now/later lands on
    /// the right judgement. nil for the debug/manual fork (no judgement to label). MCP-GATE M1.
    private var forkCallId: String?

    /// Raise the spawn fork in the island. IGNORING it auto-dismisses == `now` — zero
    /// penalty, parallelism untouched (brain_fry design-impl 1: tax the reactive spawn,
    /// never the intentional). `later` keeps the idea (+ optional verbatim prompt) so it
    /// returns at a seam — and capture only ever pairs with real retrieval (§4 / Phase 2).
    public func raiseFork(taskSummary: String, capturedPrompt: String = "", callId: String? = nil) {
        guard phase == .focusing || phase == .expired else { return }
        forkCallId = callId
        let summary = taskSummary, prompt = capturedPrompt
        islandFork = IslandFork(
            taskSummary: summary, intent: intentSummary, keptCount: openKeptCount,
            onNow:   { [weak self] in self?.forkNow() },
            onLater: { [weak self] in self?.forkLater(summary: summary, capturedPrompt: prompt) })
        forkTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.forkNow() }   // ignored == now (the reactive default)
        }
        RunLoop.main.add(t, forMode: .common)
        forkTimer = t
    }

    /// "now" (or ignoring the fork) — proceed, zero penalty. Records the now/later
    /// ground truth onto THIS fork's judgement (no-op for the debug fork, no callId).
    private func forkNow() {
        if let id = forkCallId { engine.recordAlignmentChoice(.now, forCallId: id) }
        persistAndSync()
        clearFork()
    }

    private func forkLater(summary: String, capturedPrompt: String) {
        engine.keep(summary: summary, capturedPrompt: capturedPrompt, source: .spawnFork)
        if let id = forkCallId { engine.recordAlignmentChoice(.later, forCallId: id) }
        persistAndSync()
        // The first trust-by-return moment (brain_fry §5): briefly acknowledge that the
        // idea is kept and WILL return — so "later" never feels like it vanished. The
        // count now includes the just-kept idea. Then the island collapses on its own.
        islandFork = IslandFork(taskSummary: summary, intent: intentSummary,
                                keptCount: openKeptCount, confirmed: true)
        forkTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.clearFork() }
        }
        RunLoop.main.add(t, forMode: .common)
        forkTimer = t
    }

    public func clearFork() {
        forkTimer?.invalidate(); forkTimer = nil
        islandFork = nil
        forkCallId = nil
    }

    /// A new Claude session opened while you're focusing (the SessionStart hook) — raise a
    /// quiet re-anchor nudge. No task yet at session-open, so it's awareness only: name the
    /// focus, offer the calm way back; ignoring it == carry on. Never clobbers a real
    /// capture fork already in flight. MCP-GATE Phase 4.5.
    public func raiseReanchor() {
        guard phase == .focusing || phase == .expired, islandFork == nil else { return }
        forkCallId = nil   // no judgement to label
        islandFork = IslandFork(
            taskSummary: "", intent: intentSummary, keptCount: openKeptCount, reanchor: true,
            onNow:   { [weak self] in self?.clearFork() },    // carry on
            onLater: { [weak self] in self?.clearFork() })    // ← back (the reminder is the value)
        forkTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.clearFork() }
        }
        RunLoop.main.add(t, forMode: .common)
        forkTimer = t
    }

    // MARK: - MCP relay bridge (Phase 4) — the app side of the file IPC

    private var mcpBridge: MCPEventBridge?

    /// Start watching the MCP drop-dir (the app side of the relay IPC). Called once at
    /// launch by the AppDelegate. Idempotent.
    public func startMCP() {
        guard mcpBridge == nil else { return }
        let b = MCPEventBridge(vm: self)
        mcpBridge = b
        b.start()
    }

    /// Ingest a Claude-initiated `park_vector` (the relay's durable inbox file). Idempotent
    /// by id; fills the intent context the relay can't see (Tier 0 keeps it on-device).
    public func ingestPark(_ inbox: ParkInbox) {
        engine.ingest(inbox)
        persistAndSync()
    }

    /// Record a judged `check_alignment`: the private replay log (for tuning τ) + the
    /// audit row (what crossed). Tier 0 never logs the intent as crossed. MCP-GATE Phase 3/4.
    public func recordAlignment(req: MCPRequest, result: AlignmentResult) {
        engine.logAlignment(callId: req.callId, intentSummary: intentSummary, taskSummary: req.taskSummary, result: result)
        let token = result.verdict == .aligned ? "aligned" : "continue"
        let tier1 = engine.settings.mcpPrivacy == .claudeReadsIntent
        engine.logMCPExchange(tool: .checkAlignment, inbound: req.taskSummary, outbound: token,
                              privacy: engine.settings.mcpPrivacy, crossedIntent: tier1)
        persistAndSync()
    }

    // EDGE-TRIGGER state (MCP-GATE refinement): surface drift on the VEER — the moment you
    // cross from on-track to off — not on every off-topic prompt. Re-arms when a prompt comes
    // back aligned; a cooldown backstops rapid flapping. Reset per session (in `sync`).
    private var driftArmed = true
    private var lastDriftSurfacedAt: Date?
    private static let driftConfidenceFloor = 0.5    // ignore low-confidence "maybe off" calls
    private static let driftCooldown: TimeInterval = 180   // ≥3 min between surfaces, even if it keeps reading off

    /// Decide whether a judged prompt should SURFACE (raise the island / let Tier-1 coach).
    /// Edge-triggered + cooled, so a tangent flags ONCE, not every message. Returns whether
    /// it surfaced — the relay/hook uses this so Tier-1 only nudges on a real veer.
    @discardableResult
    public func considerDrift(taskSummary: String, result: AlignmentResult, callId: String) -> Bool {
        let confidentDrift = result.verdict == .divergent && result.confidence >= Self.driftConfidenceFloor
        guard confidentDrift else { driftArmed = true; return false }   // on track / unsure → re-arm for the next veer
        let cooled = lastDriftSurfacedAt.map { Date().timeIntervalSince($0) >= Self.driftCooldown } ?? true
        guard driftArmed, cooled else { return false }                 // already flagged this episode / cooling down
        driftArmed = false
        lastDriftSurfacedAt = Date()
        raiseFork(taskSummary: taskSummary, callId: callId)            // Tier 0 island (Tier 1 also gets the in-chat nudge)
        return true
    }

    /// Flip the MCP privacy stance live (Tier 0 on-device-only ↔ Tier 1 claude-reads-intent).
    /// Persisting re-writes `status.json` immediately (the tier is in the dedup key), so the
    /// next prompt-hook sees the new tier. The full Settings toggle is Phase 5; this is the
    /// dogfood flip. MCP-GATE §5.1.
    public func setMCPPrivacy(_ p: MCPPrivacy) {
        engine.settings.mcpPrivacy = p
        persistAndSync()
    }
    public var mcpPrivacy: MCPPrivacy { engine.settings.mcpPrivacy }

    // The kept-ideas store, surfaced for the three resurface seams.
    public var keptIdeas: [KeptIdea] { engine.keptIdeas }
    public func openKeptIdeas() -> [KeptIdea] { engine.openKept() }
    public var openKeptCount: Int { engine.openKept().count }
    public func keptToday() -> [KeptIdea] { engine.keptToday() }
    public func keptThisSession() -> [KeptIdea] {
        guard let start = engine.session.startedAt else { return [] }
        return engine.keptSince(start)
    }

    /// The review/triage screen flag (a modal overlay in `RootView`, like settings/debug).
    @Published public var showingKeptReview = false
    /// This session's kept count, captured at `done()` — drives the done-screen seam.
    @Published public private(set) var lastSessionKeptCount = 0

    /// Open the end-of-day / session-end review.
    /// (The `resurfacedCount ≥ 3` "this one keeps coming back" governor — `markResurfaced`
    /// exists in the engine — is deferred until its foreground UI is built; bumping it on
    /// every modal open would just over-count, so we don't write speculative data yet.)
    public func reviewKept() { showingKeptReview = true }

    public func doKeptNow(_ idea: KeptIdea)    { engine.resolveKept(id: idea.id, to: .done);                afterKeptChange() }
    public func scheduleKept(_ idea: KeptIdea) { engine.resolveKept(id: idea.id, to: .scheduled, note: "→ a time"); afterKeptChange() }
    public func letGoKept(_ idea: KeptIdea)    { engine.resolveKept(id: idea.id, to: .droppedGently);       afterKeptChange() }

    /// "make it today's focus" — stage the idea into the command field, ready to start
    /// (normal shaping; ↵ starts it). It only GRADUATES when a session actually starts
    /// (via `pendingKept` in `startInline`), so bailing leaves it `.kept` — no loss (m2).
    public func makeKeptTodaysFocus(_ idea: KeptIdea) {
        guard engine.openKept().contains(where: { $0.id == idea.id }) else { return }
        showingKeptReview = false
        justFinished = nil          // if we came from the done screen, leave it too → land on Home
        draft = idea.summary
        refreshInline()
        recalledDraft = true        // a restore, not a fresh prediction (Rung 4)
        pendingKept = idea.id       // graduate it when the session actually starts
    }

    private func afterKeptChange() {
        engine.pruneResolved()
        persistAndSync()
        if engine.openKept().isEmpty { showingKeptReview = false }
    }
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

    /// The cold-start behavioural candidates (Rung 1): each installed app with its
    /// use-count / recency / running / our-activation signals, packed as pure data for
    /// the resolver to rank. Computed once per launch (the dominant signal — lifetime
    /// use-count — doesn't shift within a session) and reused, so typing doesn't re-read
    /// 300 apps' metadata on every keystroke. Warmed off the main actor at launch
    /// (`warmUsageCandidates`); this getter only recomputes synchronously if the very
    /// first keystroke beats the warm — at most once. Passed into every lane shape.
    private var _usageCandidates: [UsageCandidate]?
    public var usageCandidates: [UsageCandidate] {
        if let c = _usageCandidates { return c }
        let c = UsageSignals.candidates(installed: installedApps, appUsage: engine.settings.appUsage,
                                        running: UsageSignals.runningBundleIDs())
        _usageCandidates = c
        return c
    }

    /// Precompute the cold-start candidates without blocking: the cheap inputs (installed
    /// catalog, our activation counter, the running set) are snapshotted on the main actor
    /// on the next tick, then the ~300 synchronous Spotlight + Info.plist reads run on a
    /// background task. Called once at launch so the first keystroke reads a ready value.
    private func warmUsageCandidates() {
        Task { [weak self] in
            guard let self, self._usageCandidates == nil else { return }
            let installed = self.installedApps
            let appUsage = self.engine.settings.appUsage
            let running = UsageSignals.runningBundleIDs()
            let warmed = await Task.detached(priority: .utility) {
                UsageSignals.candidates(installed: installed, appUsage: appUsage, running: running)
            }.value
            if self._usageCandidates == nil { self._usageCandidates = warmed }
        }
    }

    // MARK: - Enforcement (app-activation friction; default off)

    public func disableEnforcement() { enforcementEnabled = false }
    public func bumpUsage(_ bundleID: String) { engine.bumpUsage(bundleID) }

    /// nil = let it open (enforcement off, off-lane with no session, or in-lane).
    /// Otherwise the friction to present (the 8s gray breath, or the wall).
    public func frictionCheck(_ target: Target) -> Friction? {
        guard enforcementEnabled else { return nil }
        let decision = engine.decide(target)
        let present: Friction
        switch decision {
        case .open:
            return nil
        case .wait(let seconds):
            // The gray one-breath is session-scoped — off-lane apps flow freely with no intent
            // set. (engine.decide only returns .wait while focusing, so this guard is belt-and-
            // suspenders that keeps the invariant explicit.)
            guard phase == .focusing || phase == .expired else { return nil }
            // ADR-0017: one gray flavor (the 8s breath). `strong` is retired.
            present = .pause(seconds: Int(seconds), strong: false)
        case .block:
            // The wall is ALWAYS live (ADR-0019): the block list bites even idle / in companion
            // mode, no session required. (Per-session holds only exist mid-session anyway.)
            present = .hold
        }
        // Dev guard: only armed targets actually disrupt; the rest are shadow-logged, never acted
        // on. The block list rides this too (ADR-0019, "keep it dev-guarded") — an idle wall hit on
        // an unarmed app shows up as "would block" until you arm it (or disarm the guard).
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

    /// On a notched Mac the island sits at the notch and already carries the time, so
    /// the menu-bar item stays a bare dot — no duplicate minutes. Non-notched Macs have
    /// no notch island, so the menu bar keeps the time. (show-don't-tell: one place.)
    public var menuBarShowsTime: Bool { !NotchMetrics.current().hasNotch }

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
        // A fork only makes sense mid-session — never let it float over a finished/idle
        // state (and never let a stale "later" keep with a now-empty intent). MCP-GATE M1.
        if phase != .focusing, phase != .expired {
            if islandFork != nil { clearFork() }
            driftArmed = true; lastDriftSurfacedAt = nil   // each session starts armed (edge-trigger reset)
        }
        syncLane()
    }

    // MARK: - Browser lane (Phase E1 — drives web-ext via lane.json + intentful-bridge)

    // (The site dev-guard armed set was removed 2026-06-30, ADR-0019 / option B — the browser
    // layer now gates the user's full block-list sites, not a dev-armed subset. See syncLane.)
    private static let webAuthAllow = ["accounts.", "login.", "auth.", "oauth", "sso.", "signin."]
    private static let heartbeatInterval: TimeInterval = 15   // re-stamp the lane this often while focusing
    private var lastLaneKey: String?
    private var lastHeartbeatAt: Date?

    /// Mirror the engine's site verdicts to lane.json (read by `intentful-bridge`, rendered by
    /// the extension). Gates the user's full block-list sites (always-on). Writes on change — or
    /// every `heartbeatInterval` while a wall is held to refresh the liveness stamp, so if the app
    /// dies the bridge's TTL lifts blocking (never-stuck). The engine decides — we just serialize.
    private func syncLane() {
        let focusing = (phase == .focusing || phase == .expired)
        // No dev guard + ALWAYS-ON (2026-06-30, ADR-0019 / option B): the browser layer gates the
        // user's FULL block-list sites — not a dev-armed subset — and regardless of an active session,
        // mirroring the app wall (the block list is a standing wall, idle too). Each → `.block` → the
        // WALL. (Per-site gray one-breath retired; the gray zone is the open-web/allow-list model.)
        let blockSites = engine.settings.kryptonite.compactMap { $0.type == .site ? $0.name : nil }
        let evaluated: [(String, AccessDecision)] = blockSites.map { ($0, engine.decide(.site(host: $0))) }
        let block = evaluated.filter { $0.1 != .open }.map { $0.0 }
        let walls = evaluated.filter { $0.1 == .block }.map { $0.0 }
        // The privacy tier is in the key so a Tier-1→Tier-0 downgrade rewrites status.json
        // IMMEDIATELY (drops the intent), not after the next 15s heartbeat (MCP-GATE M3).
        let key = "\(focusing)|\(engine.settings.mcpPrivacy.tier)|\(intentSummary)|\(block.joined(separator: ","))|\(walls.joined(separator: ","))"
        let now = Date()
        // Keep-alive whenever a wall is held (idle too), so the bridge's TTL never falsely lifts an
        // always-on block; it goes stale only if the app actually dies (the never-stuck guarantee).
        let refresh = !block.isEmpty && (lastHeartbeatAt.map { now.timeIntervalSince($0) >= Self.heartbeatInterval } ?? true)
        guard key != lastLaneKey || refresh else { return }
        lastLaneKey = key
        lastHeartbeatAt = now
        // writeShared mirrors the same snapshot to the home path (Chrome bridge) AND the app-group
        // container (the Safari handler + the E2 sysext, which can't read the home path). E1-Safari/E2.
        LaneFile.writeShared(focusing: focusing, block: block, walls: walls, authAllow: Self.webAuthAllow,
                             intent: focusing ? intentSummary : "", heartbeat: now.timeIntervalSince1970)
        // The MCP relay's session projection (MCP-GATE Phase 4): same heartbeat cadence,
        // so a crash goes stale within the TTL and the relay fails open. Tier 0: NO intent
        // is ever written here — only Tier 1 (claudeReadsIntent) lets it cross.
        let tier1 = engine.settings.mcpPrivacy == .claudeReadsIntent
        MCPFiles.write(MCPStatus(active: focusing, tier: engine.settings.mcpPrivacy.tier,
                                 startedAt: engine.session.startedAt?.timeIntervalSince1970,
                                 heartbeat: now.timeIntervalSince1970,
                                 intent: (tier1 && focusing) ? intentSummary : nil),
                       to: MCPFiles.statusFile)
    }
}

/// A command issued from the menu bar (ADR-0014) that the Home view acts on.
public enum HomeCommand: Equatable, Sendable { case duration, omniAdd, recall }

/// One past intent surfaced as quiet autocomplete under the command field (recall,
/// never a browsable shelf — favourites/history demoted to recall + learning). A
/// saved favourite or a finished session; selecting it restores the exact lane.
public struct RecallItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let saved: Bool        // a pinned favourite (shows the "saved" marker)
    public let kept: Bool         // a kept idea resurfacing (shows the "kept" marker; MCP-GATE Phase 2)
    public let targets: [Target]  // the exact lane to restore
    public init(id: String, text: String, saved: Bool, kept: Bool = false, targets: [Target]) {
        self.id = id; self.text = text; self.saved = saved; self.kept = kept; self.targets = targets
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

/// Which standing list a rule belongs to (ADR-0017 — two lists only). `allow` =
/// always-open essentials (safelist); `block` = your **block list** (the session-long
/// wall). The old `suspend` tier was removed — clearing the cue is the per-session
/// clear-space screen (`ClearOnStart`), not a standing list.
public enum StandingTier: String, Sendable, CaseIterable, Identifiable {
    case allow, block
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
