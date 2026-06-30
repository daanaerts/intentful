import Foundation

/// Writes the browser extension's **lane file** — the engine's current site verdicts —
/// read by `intentful-bridge` (Native Messaging) and rendered by the MV3 extension.
///
/// A sibling of `StateStore`: pure, best-effort file I/O. The engine is the brain; this
/// only serializes its decision into the small JSON contract the extension expects:
/// `{ "focusing": Bool, "block": [host], "authAllow": [hostPrefix] }`.
public enum LaneFile {
    /// `~/Library/Application Support/intentful/lane.json` — beside `state.json`.
    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("intentful", isDirectory: true)
            .appendingPathComponent("lane.json")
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
}
