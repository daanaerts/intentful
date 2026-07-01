// LaneSnapshot.swift — Phase E2 shared lane reader (the system extensions' view of the brain).
//
// Self-contained reader for the shared app-group `lane.json` — the engine's site verdicts.
// Mirrors `LaneFile` (the writer in IntentfulCore) and the two existing readers
// (`intentful-bridge` for Chrome, `SafariWebExtensionHandler` for Safari) so the content
// filter renders the SAME decision the browser layers do. Deliberately dependency-free (no
// IntentfulCore import) to keep the system extension lean — exactly like the Safari handler.
//
// The engine stays the only brain: this just deserializes its snapshot and answers
// host-level membership questions. Same matching semantics as `cs.js` / the bridge:
//   • block / walls entry matches a host iff host == entry OR host is a subdomain of it
//   • authAllow entries are host PREFIXES that always pass (identity/auth plumbing)
//   • a stale heartbeat empties walls/block → fail-OPEN (the never-stuck guarantee)
import Foundation

struct LaneSnapshot {
    var focusing = false
    /// The hard block list (kryptonite, ADR-0017) → `.drop()` at the floor. Subset of `block`.
    var walls: [String] = []
    /// walls ∪ the gray one-breath hosts. The breath is the *extension's* job (navigation
    /// fidelity for the warm card); the floor enforces only `walls`, so `block` is read for
    /// completeness/diagnostics but not dropped here.
    var block: [String] = []
    /// Host prefixes that always pass — "gate consumption, pass plumbing" (PHASE-E §5).
    var authAllow: [String] = []
    var intent = ""

    /// The app↔sysext IPC app group — must equal `LaneFile.appGroup` (team A3WF756PG4).
    static let appGroup = "A3WF756PG4.eu.intentful"
    /// Self-expiry: a lane older than this is treated as session-over → blocking lifts. Matches
    /// the bridge's `INTENTFUL_TTL` default and the Safari handler so every layer fails open alike.
    static let ttl: Double = 45

    /// `lane.json` inside the shared app-group container — the only path a sandboxed sysext can
    /// reach. `INTENTFUL_LANE_GROUP_DIR` overrides the dir for hermetic host tests.
    static func laneURL() -> URL? {
        if let p = ProcessInfo.processInfo.environment["INTENTFUL_LANE_GROUP_DIR"], !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true).appendingPathComponent("lane.json")
        }
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("lane.json")
    }

    /// Read + apply the TTL fail-open. A stale / absent / unreadable lane → empty walls (the
    /// session is over or the app is gone → stop dropping). `now` is injectable for tests.
    static func current(now: Date = Date()) -> LaneSnapshot {
        guard let url = laneURL(),
              let data = try? Data(contentsOf: url),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return LaneSnapshot() }
        let heartbeat = (raw["heartbeat"] as? Double) ?? 0
        let fresh = (now.timeIntervalSince1970 - heartbeat) < ttl
        var s = LaneSnapshot()
        s.focusing = ((raw["focusing"] as? Bool) ?? false) && fresh
        s.walls = fresh ? ((raw["walls"] as? [String]) ?? []) : []
        s.block = fresh ? ((raw["block"] as? [String]) ?? []) : []
        s.authAllow = (raw["authAllow"] as? [String]) ?? []   // not freshness-gated — never block auth
        s.intent = (raw["intent"] as? String) ?? ""
        return s
    }

    /// A host matches a list entry iff it IS that host or a subdomain of it (same rule as cs.js).
    func matches(_ host: String, in list: [String]) -> Bool {
        list.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    /// True when this host is identity/auth plumbing that must always pass (beats any block).
    func isAuthPlumbing(_ host: String) -> Bool {
        authAllow.contains { !$0.isEmpty && host.hasPrefix($0) }
    }
    /// The floor's verdict for a host: a wall is a hard drop; everything else passes here.
    var isFocusedSession: Bool { focusing }
}
