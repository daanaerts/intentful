import Foundation

/// Writes the browser extension's **lane file** — the engine's current site verdicts —
/// read by `intentful-bridge` (Native Messaging) and rendered by the MV3 extension.
///
/// A sibling of `StateStore`: pure, best-effort file I/O. The engine is the brain; this
/// only serializes its decision into the small JSON contract the extension expects:
/// `{ "focusing": Bool, "block": [host], "authAllow": [hostPrefix] }`.
public enum LaneFile {
    /// The app↔extension/sysext IPC app group (ADR-0004 / Phase E1-Safari + E2). Matches the
    /// `$(TeamIdentifierPrefix)eu.intentful` entitlement in `systemext-spike/*.entitlements`
    /// (team A3WF756PG4, Wildflyer B.V.) and the LuLu convention (no `group.` prefix on macOS).
    public static let appGroup = "A3WF756PG4.eu.intentful"

    /// `~/Library/Application Support/intentful/lane.json` — beside `state.json`. Read by
    /// `intentful-bridge` (the Chrome Native-Messaging host), which runs unsandboxed in the
    /// user's home, so this plain path works for the Chrome layer.
    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("intentful", isDirectory: true)
            .appendingPathComponent("lane.json")
    }

    /// `lane.json` inside the shared **app-group container** — the only path a *sandboxed*
    /// reader (the Safari Web Extension's `SafariWebExtensionHandler`, the E2 content-filter
    /// sysext) can reach; it cannot read the home-relative `defaultURL()`. Returns nil when the
    /// process isn't signed with the app-group entitlement (e.g. unsigned `swift run` dev builds)
    /// — callers then simply skip the mirror, and the Chrome path via `defaultURL()` is unaffected.
    /// `INTENTFUL_LANE_GROUP_DIR` overrides the container dir for hermetic tests.
    public static func appGroupURL() -> URL? {
        if let p = ProcessInfo.processInfo.environment["INTENTFUL_LANE_GROUP_DIR"], !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true).appendingPathComponent("lane.json")
        }
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        return container.appendingPathComponent("lane.json")
    }

    /// Atomically write the lane. `block` = hosts to gate; `walls` = the subset of `block` that
    /// are the **wall** (block list → `.block`, no "open anyway") vs the rest, which are the gray
    /// **one-breath** (`.wait`, an 8s breath then open) — ADR-0017; the block page renders the
    /// right mode per host. `authAllow` = host prefixes that always pass (identity/auth plumbing);
    /// `intent` = the active session summary (the block page re-anchors to it); `heartbeat` = a
    /// liveness stamp (epoch seconds) the bridge uses for TTL self-expiry — if the app dies and the
    /// stamp goes stale, blocking lifts (the never-stuck guarantee). `walls` is additive: an older
    /// bridge/extension that ignores it just renders every blocked host the same (loss-resistant).
    /// Best-effort — never throws into the caller.
    public static func write(focusing: Bool, block: [String], walls: [String] = [], authAllow: [String],
                             intent: String, heartbeat: Double, to url: URL = defaultURL()) {
        let lane: [String: Any] = ["focusing": focusing, "block": block, "walls": walls,
                                   "authAllow": authAllow, "intent": intent, "heartbeat": heartbeat]
        guard let data = try? JSONSerialization.data(
            withJSONObject: lane, options: [.sortedKeys, .prettyPrinted]) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Write the lane to **every** consumer at once: the home-relative `defaultURL()` (the Chrome
    /// `intentful-bridge`) AND the app-group container (`appGroupURL()`, the Safari handler + the
    /// E2 sysext) when that container is reachable. One identical snapshot, same schema, same
    /// heartbeat — so all three layers render the same verdict and inherit the same never-stuck
    /// TTL. The app-group mirror is best-effort and silently skipped on unsigned dev builds.
    public static func writeShared(focusing: Bool, block: [String], walls: [String] = [],
                                   authAllow: [String], intent: String, heartbeat: Double) {
        write(focusing: focusing, block: block, walls: walls, authAllow: authAllow,
              intent: intent, heartbeat: heartbeat, to: defaultURL())
        if let group = appGroupURL() {
            write(focusing: focusing, block: block, walls: walls, authAllow: authAllow,
                  intent: intent, heartbeat: heartbeat, to: group)
        }
    }
}
