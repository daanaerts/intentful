import Foundation

/// Turns free text into an `Intent` and a base `Plan`. Today: rules. Tomorrow:
/// an on-device LLM (Apple Foundation Models) behind this same protocol.
public protocol IntentParser: Sendable {
    func parse(_ text: String) -> Intent
    func basePlan(for intent: Intent) -> Plan
}

public struct RuleBasedIntentParser: IntentParser {
    public init() {}

    public func parse(_ text: String) -> Intent {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        return Intent(
            rawText: raw,
            summary: Self.makeSummary(raw),
            kind: Self.classify(lower),
            plannedDuration: Self.extractDuration(lower)
        )
    }

    public func basePlan(for intent: Intent) -> Plan {
        switch intent.kind {
        case .deepWork:
            return Plan(openFreely: apps("Xcode", "Terminal", "Notion", "Obsidian", "Pages", "Preview")
                                  + sites("github.com", "docs.google.com", "localhost"),
                        waits: socialPack)
        case .communication:
            return Plan(openFreely: apps("Mail", "Calendar", "Slack", "Messages", "Contacts")
                                  + sites("mail.google.com", "calendar.google.com"),
                        waits: sites("youtube.com", "reddit.com", "instagram.com", "tiktok.com", "x.com"))
        case .learning:
            return Plan(openFreely: apps("Safari", "Books", "Notion", "Preview")
                                  + sites("youtube.com", "wikipedia.org", "docs.google.com"),
                        waits: sites("reddit.com", "instagram.com", "tiktok.com", "x.com"))
        case .admin:
            return Plan(openFreely: apps("Mail", "Calendar", "Numbers", "Safari") + sites("docs.google.com"),
                        waits: socialPack)
        case .freePlay:
            // Sanctioned rest — the "play" apps are the point. Nothing waits.
            return Plan(openFreely: socialPack + apps("Safari", "Music", "Photos", "TV"), waits: [])
        case .unknown:
            return Plan(openFreely: apps("Safari"), waits: socialPack)
        }
    }

    // MARK: catalog helpers

    private func apps(_ names: String...) -> [Target] { names.map { Target(type: .app, name: $0) } }
    private func sites(_ names: String...) -> [Target] { names.map { Target(type: .site, name: $0) } }
    private var socialPack: [Target] {
        ["x.com", "youtube.com", "reddit.com", "instagram.com", "tiktok.com", "facebook.com", "news.ycombinator.com"]
            .map { Target(type: .site, name: $0) }
    }

    // MARK: parsing

    static func extractDuration(_ s: String) -> TimeInterval? {
        if s.contains("half an hour") || s.contains("half hour") { return 30 * 60 }
        if s.contains("an hour") || s.contains("a hour") { return 60 * 60 }
        if let h = firstCapture(#"(\d+(?:\.\d+)?)\s*(?:hours|hour|hrs|hr|h)\b"#, in: s) { return h * 3600 }
        if let m = firstCapture(#"(\d+)\s*(?:minutes|minute|mins|min|m)\b"#, in: s) { return m * 60 }
        // bare number, but never a digit glued to letters ("Q3" must not become 3 minutes)
        if let n = firstCapture(#"(?:^|[^a-z0-9])(\d{1,3})(?=[^a-z0-9]|$)"#, in: s), n >= 5, n <= 600 {
            return n * 60
        }
        return nil
    }

    static func classify(_ s: String) -> IntentKind {
        func has(_ words: [String]) -> Bool { words.contains { s.contains($0) } }
        if has(["free play", "chill", "relax", "scroll", "unwind", "fun", "game", "social",
                "youtube", "reddit", "tiktok", "instagram", "twitter", " x "]) { return .freePlay }
        if has(["email", "inbox", "slack", "reply", "respond", "messages", "dm ", "mail"]) { return .communication }
        if has(["learn", "study", "read ", "reading", "course", "tutorial", "research"]) { return .learning }
        if has(["admin", "expense", "invoice", "tax", "errand", "paperwork", "bills"]) { return .admin }
        return .deepWork
    }

    static func makeSummary(_ raw: String) -> String {
        var s = raw
        let cuts = [
            #"\s+for\s+about\s+\d+.*$"#,
            #"\s+for\s+(?:an?|half an)\s+hour.*$"#,
            #"\s+for\s+\d+.*$"#,
            #"\s+~?\s*\d+\s*(?:minutes|minute|mins|min|m|hours|hour|hrs|hr|h)\b.*$"#,
        ]
        for pat in cuts {
            if let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? raw : s
    }

    static func firstCapture(_ pattern: String, in s: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(s.startIndex..., in: s)
        guard let m = re.firstMatch(in: s, range: range),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return Double(s[r])
    }
}
