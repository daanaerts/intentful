import Foundation
import IntentfulCore

/// ⚠️ PARKED — not wired into any flow today (no call sites). Built for a
/// "model proposes the lane, we snap its strings to real catalog targets" path
/// that the shipping `HybridIntentParser` deliberately does NOT take: the
/// on-device model only classifies kind+minutes; rules + the user build the lane.
/// Kept for when/if that path returns. If you're tracing the live pipeline, this
/// isn't in it — start from `HybridIntentParser.prepare`.
///
/// Snaps a raw model-suggested string to an EXACT catalog Target, or drops it.
/// This is what keeps the weak-at-the-lane LLM honest: "YouToob" → nil,
/// "xcode" → the real Xcode target, "youtube" → youtube.com.
public enum Snapper {
    public static func snap(_ raw: String, type: TargetType, candidates: [Target]) -> Target? {
        let q = normalized(raw, type)
        guard !q.isEmpty else { return nil }
        if let exact = candidates.first(where: {
            normalized($0.name, type) == q || ($0.bundleID.map { $0.lowercased() == raw.lowercased() } ?? false)
        }) { return exact }
        var best: (Target, Int)?
        for c in candidates {
            let d = levenshtein(q, normalized(c.name, type))
            if d <= 2, best == nil || d < best!.1 { best = (c, d) }
        }
        return best?.0
    }

    static func normalized(_ s: String, _ type: TargetType) -> String {
        var x = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if type == .app, x.hasSuffix(".app") { x = String(x.dropLast(4)) }
        if type == .site { x = TargetMatcher.normalizedHost(x) }
        return x
    }

    static func levenshtein(_ s1: String, _ s2: String) -> Int {
        let a = Array(s1), b = Array(s2)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                cur[j] = Swift.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}
