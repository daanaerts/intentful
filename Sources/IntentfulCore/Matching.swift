import Foundation

/// Smart matching so an allow/block entry covers what the user actually means:
/// apps match by bundle identifier (the display name is just for humans), and a
/// site entry like "youtube.com" matches `m.youtube.com` and every path under it.
public enum TargetMatcher {
    public static func matches(_ probe: Target, anyOf list: [Target]) -> Bool {
        list.contains { matches(probe, $0) }
    }

    public static func matches(_ probe: Target, _ entry: Target) -> Bool {
        guard probe.type == entry.type else { return false }
        switch probe.type {
        case .app:
            if let a = probe.bundleID, let b = entry.bundleID {
                return a.caseInsensitiveCompare(b) == .orderedSame
            }
            return probe.name.caseInsensitiveCompare(entry.name) == .orderedSame
        case .site:
            let p = normalizedHost(probe.name)
            let e = normalizedHost(entry.name)
            return p == e || p.hasSuffix("." + e) || e.hasSuffix("." + p)
        }
    }

    /// Lowercase, drop scheme/path/port and a leading "www." — a pragmatic
    /// registrable-domain approximation (good enough until we add the PSL).
    public static func normalizedHost(_ raw: String) -> String {
        var h = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        if let colon = h.firstIndex(of: ":") { h = String(h[..<colon]) }
        if h.hasPrefix("www.") { h = String(h.dropFirst(4)) }
        return h
    }
}
