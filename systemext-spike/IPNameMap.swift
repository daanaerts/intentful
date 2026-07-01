// IPNameMap.swift — Phase E2 name oracle store (bridges the DNS proxy → the content filter).
//
// The two sysexts are SEPARATE processes: `NEDNSProxyProvider` sees classic-DNS names
// (pre-encryption), `NEFilterDataProvider` sees IP-only flows for Chrome/Chromium (which hands
// the filter no SNI). So the proxy records name→IP here and the filter looks IP→name back up —
// that's how Chrome flows get judged by DOMAIN. They can't share memory, so the channel is a
// small file in the shared app-group container (atomic writes; bounded; entries self-expire).
//
// Dependency-free by design (no IntentfulCore), like LaneSnapshot / the Safari handler.
import Foundation

/// A tiny IP→hostname store persisted to the app group. Written by the DNS proxy, read by the
/// filter. Entries carry a timestamp and expire (a resolver reassigns IPs), so a stale mapping
/// can't cause a lingering wrong-domain drop — it just falls back to "unidentified → allow".
struct IPNameMap {
    /// `~/…/<appgroup>/ipnames.json` — `{ "<ip>": { "host": String, "ts": epochSeconds } }`.
    /// `INTENTFUL_LANE_GROUP_DIR` overrides the container dir for hermetic host tests (shared
    /// with LaneSnapshot so a test seeds both lane + name-map in one place).
    static func storeURL() -> URL? {
        if let p = ProcessInfo.processInfo.environment["INTENTFUL_LANE_GROUP_DIR"], !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true).appendingPathComponent("ipnames.json")
        }
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: LaneSnapshot.appGroup)?
            .appendingPathComponent("ipnames.json")
    }

    /// How long a learned IP→name mapping is trusted. Short enough that IP churn self-heals,
    /// long enough to outlive a page's flows. (DNS TTLs for the distraction CDNs are ~minutes.)
    static let entryTTL: Double = 600
    /// Keep the newest N mappings; the file stays small and bounded (belt on a long session).
    static let capacity = 4096

    // MARK: - writer (DNS proxy side)

    /// Record that `host` currently resolves to `ip`. Best-effort, atomic; prunes stale + excess.
    /// Coarse and simple on purpose — the VM pass tunes throughput (debounce / batching) if the
    /// per-answer write cost shows up. Never throws into the caller.
    static func record(host: String, ip: String, now: Date = Date()) {
        guard let url = storeURL(), !host.isEmpty, !ip.isEmpty else { return }
        var map = load(url) ?? [:]
        map[ip] = ["host": host, "ts": now.timeIntervalSince1970]
        prune(&map, now: now)
        save(map, to: url)
    }

    // MARK: - reader (filter side)

    /// The hostname currently associated with `ip`, if any fresh mapping exists.
    static func host(for ip: String, now: Date = Date()) -> String? {
        guard let url = storeURL(), let map = load(url), let e = map[ip],
              let host = e["host"] as? String,
              let ts = e["ts"] as? Double, (now.timeIntervalSince1970 - ts) < entryTTL
        else { return nil }
        return host
    }

    // MARK: - file I/O

    private static func load(_ url: URL) -> [String: [String: Any]]? {
        guard let data = try? Data(contentsOf: url),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: Any]]
        else { return nil }
        return raw
    }
    private static func save(_ map: [String: [String: Any]], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: map, options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
    private static func prune(_ map: inout [String: [String: Any]], now: Date) {
        // drop expired
        for (ip, e) in map {
            let ts = (e["ts"] as? Double) ?? 0
            if (now.timeIntervalSince1970 - ts) >= entryTTL { map[ip] = nil }
        }
        // cap: keep the most-recent `capacity` by timestamp
        if map.count > capacity {
            let keep = map.sorted { ($0.value["ts"] as? Double ?? 0) > ($1.value["ts"] as? Double ?? 0) }
                .prefix(capacity)
            map = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }
}
