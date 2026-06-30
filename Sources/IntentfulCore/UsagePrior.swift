import Foundation

// MARK: - The cold-start behavioural prior (Rung 1)
//
// The reframe (eval/personalization/STRATEGY.md): the right app-pick is NOT in the
// words or in /Applications — it's in the person's behaviour. So the cold-start
// guess (first time we've ever seen this intent) is *"what do you actually use"*,
// read off the machine, NOT *"what's the famous app for this kind"* (the old base
// table, which the spike proved is a cold-start liability — confidently wrong for
// anyone with their own stack: VSCode 162 vs Xcode 14).
//
// This file is the PURE half (no system APIs): the category model, the keyword
// classifier, the candidate shape, and the ranker. The system layer (`UsageSignals`
// in IntentfulIntelligence) fills the candidates from `kMDItemUseCount`, recency,
// running apps, and our own activation counter, then calls the ranker here. Keeping
// it pure means the "VSCode beats Xcode" guarantee is a unit test, not a probe.
//
// Faithful port of `usage_prior_pick` / `infer_category` / `CATEGORY_APPS` /
// `KIND_CATEGORIES` from eval/personalization/{methods,sim}.py.

/// The coarse activity a focus intent is about. Read off the *words* for the
/// utterance, and off the *app* for each candidate; a candidate competes for the
/// cold-start pick only when its category matches the utterance's. Deliberately the
/// same twelve buckets the spike validated.
public enum IntentCategory: String, Codable, Sendable, CaseIterable, Equatable {
    case code, write, design, mail, chat, calendar, sheets, research, video, music, social, finance

    /// Which categories a `kind` tends to draw from — the fallback when the words
    /// name no category but the LLM gave us a kind. (Ports `KIND_CATEGORIES`.)
    public static func categories(for kind: IntentKind) -> [IntentCategory] {
        switch kind {
        case .deepWork:      return [.code, .write, .design]
        case .communication: return [.mail, .chat, .calendar]
        case .learning:      return [.research, .write]
        case .admin:         return [.calendar, .sheets, .mail, .finance]
        case .freePlay:      return [.video, .music, .social]
        case .unknown:       return []
        }
    }

    /// Map a macOS `LSApplicationCategoryType` (the App Store category an app
    /// declares in its Info.plist, e.g. `public.app-category.developer-tools`) to one
    /// of ours. A real, first-party, on-device membership signal — used as the
    /// *secondary* hint after the curated table, so unknown apps still get placed.
    public static func from(lsApplicationCategory raw: String?) -> IntentCategory? {
        guard let r = raw?.lowercased() else { return nil }
        if r.contains("developer") { return .code }
        if r.contains("graphics-design") || r.contains("photography") { return .design }
        if r.contains("social-networking") { return .social }
        if r.contains("music") { return .music }
        if r.contains("video") || r.contains("entertainment") { return .video }
        if r.contains("finance") { return .finance }
        if r.contains("news") || r.contains("reference") || r.contains("education") { return .research }
        if r.contains("business") { return .sheets }
        if r.contains("productivity") { return .write }   // broad; the curated table refines the knowns
        return nil
    }

    /// The curated, ordered list of well-known apps per category — head = most
    /// "famous/canonical" for that category. Two jobs: (1) place a known app into a
    /// category when its `LSApplicationCategoryType` is missing or too generic
    /// (Mail/Slack/Calendar all read "productivity"), and (2) provide a *famous
    /// rank* for the minimal floor + tie-break when behaviour is silent. Ported &
    /// widened from `sim.CATEGORY_APPS`. Match is on the app's display name.
    public static let famousApps: [IntentCategory: [String]] = [
        .code:     ["Xcode", "Visual Studio Code", "VS Code", "VSCode", "Cursor", "Zed", "Nova",
                    "Sublime Text", "Fleet", "Android Studio", "IntelliJ IDEA", "PyCharm", "WebStorm",
                    "Terminal", "iTerm"],
        .write:    ["Pages", "Microsoft Word", "Word", "Notion", "Obsidian", "iA Writer", "Bear",
                    "Ulysses", "Craft", "Drafts"],
        .design:   ["Figma", "Sketch", "Adobe Photoshop", "Photoshop", "Affinity Designer",
                    "Affinity Photo", "Pixelmator Pro", "Adobe Illustrator", "Illustrator"],
        .mail:     ["Mail", "Spark", "Microsoft Outlook", "Outlook", "Airmail", "Mimestream", "Canary Mail"],
        .chat:     ["Slack", "Messages", "Discord", "Telegram", "WhatsApp", "Microsoft Teams", "zoom.us"],
        .calendar: ["Calendar", "Fantastical", "Notion Calendar", "Cron"],
        .sheets:   ["Numbers", "Microsoft Excel", "Excel"],
        .research: ["Safari", "Google Chrome", "Chrome", "Arc", "Firefox", "Microsoft Edge",
                    "Brave Browser", "Books", "Preview"],
        .video:    ["TV", "Netflix", "Plex", "IINA", "VLC", "QuickTime Player"],
        .music:    ["Music", "Spotify"],
        .social:   ["X", "Instagram", "Reddit", "TikTok"],
        .finance:  ["Numbers", "QuickBooks", "Banktivity"],
    ]

    /// The curated category for a known app by display name (case-insensitive),
    /// preferring the most specific table that lists it. nil when the app isn't a
    /// known one — the caller then falls back to its `LSApplicationCategoryType`.
    public static func hint(forAppName name: String) -> IntentCategory? {
        let n = name.lowercased()
        for cat in IntentCategory.allCases {
            if (famousApps[cat] ?? []).contains(where: { $0.lowercased() == n }) { return cat }
        }
        return nil
    }

    /// How "famous/canonical" an app is for a category (0 = most). Drives the tie-
    /// break and the minimal floor when behaviour is silent. Unknown apps sort last.
    public func famousRank(appName: String) -> Int {
        let n = appName.lowercased()
        return (IntentCategory.famousApps[self] ?? []).firstIndex { $0.lowercased() == n } ?? Int.max
    }
}

/// Infer the activity category from the *words alone* — no LLM, no behaviour. The
/// signal that IS in the sentence ("code the parser" → code) but never the app pick
/// (which the words can't reveal). Ports `methods.infer_category`'s keyword map.
public enum CategoryInference {
    /// nil when no keyword matches — the caller falls back to the LLM's `kind`.
    public static func infer(_ text: String) -> IntentCategory? {
        let low = text.lowercased()
        var best: IntentCategory?
        var bestScore = 0
        for (cat, kws) in keywords {
            let score = kws.reduce(0) { $0 + (low.contains($1) ? 1 : 0) }
            if score > bestScore { best = cat; bestScore = score }
        }
        return best
    }

    /// keyword → category. Seeded from the spike's `_CATEGORY_KEYWORDS` and adapted for
    /// real phrasing (e.g. "bug" not the over-broad "fix"; widened with common synonyms).
    /// Iterated in a fixed category order so ties resolve deterministically.
    static let keywords: [(IntentCategory, [String])] = [
        (.code,     ["code", "coding", "build", "debug", "refactor", "parser", "api", "cli", "ship",
                     "hack", "bug", "engine", "tokenizer", "compile", "deploy", "backend", "frontend"]),
        (.write,    ["write", "writing", "draft", "memo", "blog", "post", "spec", "notes", "proposal",
                     "polish", "doc ", "essay", "article", "journal"]),
        (.design,   ["design", "mock", "lay out", "layout", "screens", "icon", "redesign", "figma",
                     "wireframe", "prototype"]),
        (.mail,     ["email", "emails", "inbox", "reply", "mail", "investors", "support queue"]),
        (.chat,     ["slack", "dms", "chat", "standup", "the team", "discord"]),
        (.calendar, ["plan ", "schedule", "calendar", "sprint", "block out", "agenda"]),
        (.sheets,   ["expenses", "budget", "invoices", "forecast", "reconcile", "spreadsheet"]),
        (.research, ["research", "read ", "reading", "study", "look into", "learn", "docs", "swiftui", "models"]),
        (.video,    ["watch", "movie", "episode", "show", "netflix", "youtube"]),
        (.music,    ["listen", "playlist", "music"]),
        (.social,   ["scroll", "twitter", "feeds", "reddit", "instagram", "doomscroll", "tiktok"]),
        (.finance,  ["taxes", "pay bills", "bank", "banking"]),
    ]

    /// keyword lookup kept as a dict for callers that want it; iteration above uses
    /// the ordered array so the result is deterministic.
    static var keywordsByCategory: [IntentCategory: [String]] {
        Dictionary(uniqueKeysWithValues: keywords.map { ($0.0, $0.1) })
    }
}

/// One installed app with the behavioural signals needed to rank it for cold start.
/// PURE DATA — the system layer (`UsageSignals`) fills these from the OS; this type
/// (and the ranker below) never touch the system, so the ranking is unit-testable.
/// `lastUsedDaysAgo` is pre-resolved against "now" by the reader so Core stays free
/// of `Date()`. Any subset of signals present sharpens the guess (the *ensemble* —
/// no single attribute is load-bearing, since ~half of apps read a null use-count).
public struct UsageCandidate: Sendable, Equatable {
    public var target: Target               // carries the real bundle id → icon + matching
    public var category: IntentCategory?    // resolved by the reader (curated hint, else LS type)
    public var useCount: Int                // kMDItemUseCount (LaunchServices lifetime); 0 == null/unused
    public var lastUsedDaysAgo: Double?     // from kMDItemLastUsedDate; nil == never/unknown
    public var running: Bool                // open right now (NSWorkspace)
    public var activationCount: Int         // our own watch-loop counter (Settings.appUsage) — launcher-independent

    public init(target: Target, category: IntentCategory?, useCount: Int = 0,
                lastUsedDaysAgo: Double? = nil, running: Bool = false, activationCount: Int = 0) {
        self.target = target
        self.category = category
        self.useCount = useCount
        self.lastUsedDaysAgo = lastUsedDaysAgo
        self.running = running
        self.activationCount = activationCount
    }

    /// The ensemble score. Frequency (lifetime launches + our own activations) is the
    /// verified primary; "open now" and "used recently" are bounded boosts that break
    /// ties and rank apps whose use-count reads null — they can't overturn a real
    /// frequency gap (VSCode 162 still beats a running, recent Xcode 14). All weights
    /// are documented and intentionally simple; the watch-loop (Loop 1) owns the rest.
    public var score: Double {
        let frequency = Double(useCount) + Double(activationCount)   // both count launches
        let runningBoost = running ? 25.0 : 0.0
        let recencyBoost: Double = {
            guard let d = lastUsedDaysAgo, d >= 0 else { return 0 }
            return 20.0 * exp(-d / 7.0)                              // ~1-week e-fold, ≤ 20
        }()
        return frequency + runningBoost + recencyBoost
    }
}

/// The cold-start app ranker. Given the utterance/kind and the behavioural
/// candidates, returns the user's most-used installed app(s) in the implied
/// category — top pick plus any co-tool within 50% of its score. Empty only when
/// there are no candidates in any relevant category. Ports `usage_prior_pick`.
public enum UsagePrior {
    /// Default lane width for a cold guess — small on purpose (the spike's champion
    /// picks 1 + co-tools; a fat famous list is what users delete). Editing adds more.
    public static let defaultLimit = 3

    /// The cold-start picks for an utterance. Category comes from the words first
    /// (precise: "code" vs "design" within deepWork), falling back to the kind's
    /// categories when the words name none. Ranking: ensemble score desc, then famous
    /// rank, then name — so a silent machine still yields the single most-famous
    /// installed app (the minimal default), never an empty lane.
    public static func coldStartApps(summary: String, kind: IntentKind,
                                     candidates: [UsageCandidate], limit: Int = defaultLimit) -> [Target] {
        guard !candidates.isEmpty else { return [] }
        let cats: [IntentCategory]
        if let c = CategoryInference.infer(summary) { cats = [c] }
        else { cats = IntentCategory.categories(for: kind) }
        guard !cats.isEmpty else { return [] }
        return rank(in: cats, candidates: candidates, limit: limit)
    }

    /// Rank candidates restricted to `cats`. Exposed for tests that want to pin the
    /// category explicitly (the "VSCode beats Xcode" guarantee).
    public static func rank(in cats: [IntentCategory], candidates: [UsageCandidate],
                            limit: Int = defaultLimit) -> [Target] {
        let pool = candidates.filter { c in c.category.map(cats.contains) ?? false }
        guard !pool.isEmpty else { return [] }
        // Stable, deterministic order: score desc, then most-famous, then name.
        let ranked = pool.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            let ra = bestFamousRank(a, in: cats), rb = bestFamousRank(b, in: cats)
            if ra != rb { return ra < rb }
            return a.target.name.localizedCaseInsensitiveCompare(b.target.name) == .orderedAscending
        }
        let top = ranked[0]
        // No behavioural signal anywhere → the single most-famous installed app is the
        // honest floor (the watch-loop fixes it from session 1). Don't fan out famous
        // apps the user never opened.
        guard top.score > 0 else { return [top.target] }
        var out = [top.target]
        for c in ranked.dropFirst() where out.count < limit {
            if c.score >= 0.5 * top.score { out.append(c.target) } else { break }
        }
        return out
    }

    private static func bestFamousRank(_ c: UsageCandidate, in cats: [IntentCategory]) -> Int {
        cats.map { $0.famousRank(appName: c.target.name) }.min() ?? Int.max
    }
}
