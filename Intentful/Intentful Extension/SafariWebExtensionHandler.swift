//
//  SafariWebExtensionHandler.swift
//  Intentful Extension — the Safari Web Extension's native host (Phase E1-Safari).
//
//  Role: the Safari counterpart of `intentful-bridge` (the Chrome Native-Messaging host).
//  Safari has no persistent native-messaging port and no Chrome-style host manifest, so the
//  bridge's push model becomes a REQUEST/RESPONSE handler: background.js calls
//  `browser.runtime.sendNativeMessage(...)` and we answer with the current lane. The
//  extension polls (on navigation + a short interval) instead of receiving live pushes.
//
//  The engine stays the brain: the app writes the lane snapshot into the shared app-group
//  container (LaneFile.writeShared → appGroupURL); we only read it and apply the same TTL
//  fail-open the bridge uses (a crashed/force-quit app can never leave Safari stuck). Kept
//  dependency-free (no IntentfulCore import), mirroring the self-contained bridge.
//
import SafariServices
import os.log

class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    /// The app↔extension IPC app group — must equal `LaneFile.appGroup` (team A3WF756PG4).
    static let appGroup = "A3WF756PG4.eu.intentful"
    /// Self-expiry: a lane older than this is treated as session-over → blocking lifts. Matches
    /// the bridge's `INTENTFUL_TTL` default (45s) so Chrome and Safari fail open identically.
    static let ttl: Double = 45

    func beginRequest(with context: NSExtensionContext) {
        let response = NSExtensionItem()
        // Always answer with the current lane, regardless of what the page sent (the request is
        // just "give me the lane", exactly like the bridge treats any inbound message).
        let lane = Self.effectiveLane()
        if #available(macOS 11.0, *) {
            response.userInfo = [SFExtensionMessageKey: ["type": "lane", "lane": lane]]
        } else {
            response.userInfo = ["message": ["type": "lane", "lane": lane]]
        }
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

    /// `lane.json` inside the shared app-group container — the only path this sandboxed appex can
    /// reach (it can't read the app's home-relative Application Support). nil if the entitlement
    /// isn't present (then we fail open below).
    static func laneURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("lane.json")
    }

    /// The lane the extension should render: raw `focusing` + walls/block gated by the TTL,
    /// heartbeat stripped. Identical semantics to `intentful-bridge`'s `effectiveLane()` —
    /// block-list walls are always-on (ADR-0019: gated by freshness, not by `focusing`), and a
    /// stale/absent file empties them (fail-OPEN, never-stuck).
    static func effectiveLane() -> [String: Any] {
        guard let url = laneURL(),
              let data = try? Data(contentsOf: url),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            os_log(.default, "intentful: no readable lane → fail open")
            return ["focusing": false, "block": [], "walls": [], "authAllow": [], "intent": ""]
        }
        let focusing = (raw["focusing"] as? Bool) ?? false
        let heartbeat = (raw["heartbeat"] as? Double) ?? 0
        let fresh = (Date().timeIntervalSince1970 - heartbeat) < ttl
        return [
            "focusing": focusing && fresh,
            "block": fresh ? (raw["block"] ?? []) : [],
            "walls": fresh ? (raw["walls"] ?? []) : [],
            "authAllow": raw["authAllow"] ?? [],
            "intent": raw["intent"] ?? "",
        ]
    }
}
