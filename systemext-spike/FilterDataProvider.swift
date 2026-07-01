// FilterDataProvider.swift — Phase E2 content-filter system extension (the robustness floor).
// Compile-verified against the macOS 26.2 SDK. Wired to the shared lane 2026-07-01; not yet an
// Xcode build target (targets deferred — see systemext-spike/README).
//
// Role: a browser-independent allow/drop verdict per network flow, covering every browser AND
// non-browser app at once. It sees IP + TLS-SNI host (remoteHostname is nil for Chrome/Chromium
// → resolve via IPNameMap, fed by DNSProxyProvider). The engine stays the brain: this only
// RENDERS the current lane (LaneSnapshot ← the shared app-group lane.json) as a verdict.
//
// Floor semantics (ADR-0017 + PHASE-E §2): the filter enforces the **wall** (block list) as a
// hard `.drop()`. The gray one-breath is the *extension's* job (it has navigation fidelity to
// render the warm 8s card cleanly; a per-flow network filter cannot), so breath hosts pass here.
// Never-stuck is inherited from the lane's TTL fail-open: a stale/absent lane → empty walls →
// nothing is dropped, even if the app died.
import Foundation
import NetworkExtension
import Network

final class FilterDataProvider: NEFilterDataProvider {

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        // Consult us on every outbound socket flow; default-allow anything we don't rule on. The
        // real policy is the per-flow verdict below — this just routes flows to handleNewFlow.
        let allOutbound = NENetworkRule(
            remoteNetwork: nil, remotePrefix: 0, localNetwork: nil, localPrefix: 0,
            protocol: .any, direction: .outbound)
        let settings = NEFilterSettings(
            rules: [NEFilterRule(networkRule: allOutbound, action: .filterData)],
            defaultAction: .allow)
        apply(settings) { completionHandler($0) }
    }

    override func stopFilter(with reason: NEProviderStopReason,
                             completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    // DEV BLAST-RADIUS GUARD (ADR-0003, site-side) — "let's not kill my computer."
    // The verdict DEFAULTS to .allow(); only these domains are even *eligible* to be dropped
    // while developing, so a bug / unknown host / Chrome IP-only miss all bias to ALLOW — the
    // over-block radius is provably ≤ these domains (+ subdomains, minus the auth carve-out).
    // This is intersected WITH the lane: a host is dropped only if it's both armed here AND a
    // wall in the live lane. Loosen deliberately (empty set = "trust the lane") — never by default.
    // youtube.com stays deferred: its Google-SSO redirect hop is the one that can break the dev's
    // own login; it returns later behind the auth carve-out. Override via INTENTFUL_ARMED (csv).
    private static let devBlockableDomains: Set<String> = {
        if let raw = ProcessInfo.processInfo.environment["INTENTFUL_ARMED"] {
            return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                          .filter { !$0.isEmpty })
        }
        return ["x.com", "instagram.com", "facebook.com"]
    }()

    // Built-in auth prefixes that always pass even before the lane's own authAllow is consulted —
    // a floor under the floor so identity plumbing survives a bad/empty lane. (PHASE-E §5 seed.)
    private static let builtinAuthPrefixes = ["accounts.", "login.", "auth.", "authn.",
                                              "oauth", "sso.", "signin.", "idmsa.", "appleid."]

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard let socket = flow as? NEFilterSocketFlow else { return .allow() }

        // Identify the destination host: SNI (Safari/WebKit/Firefox) or, for Chrome's IP-only
        // flows, the name the DNS proxy learned for this IP. Unidentified → ALLOW (never guess).
        let host: String
        if let sni = socket.remoteHostname?.lowercased(), !sni.isEmpty {
            host = sni
        } else if let ip = Self.ipString(from: socket.remoteFlowEndpoint),
                  let learned = IPNameMap.host(for: ip)?.lowercased() {
            host = learned
        } else {
            return .allow()
        }

        // 1) auth/plumbing is supreme — always passes so a block never breaks SSO (§5).
        if Self.builtinAuthPrefixes.contains(where: { host.hasPrefix($0) }) { return .allow() }
        // 2) dev guard: outside the armed set → always allowed (default-open blast radius).
        guard Self.isArmed(host) else { return .allow() }

        // 3) render the live lane (TTL fail-open baked in). authAllow beats the wall; only a wall
        //    host is dropped — the gray one-breath is passed to the extension layer.
        let lane = LaneSnapshot.current()
        if lane.isAuthPlumbing(host) { return .allow() }
        if lane.matches(host, in: lane.walls) { return .drop() }
        return .allow()
    }

    private static func isArmed(_ host: String) -> Bool {
        if devBlockableDomains.isEmpty { return true }   // deliberate: "trust the lane, no guard"
        return devBlockableDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// The dotted/canonical IP string for a flow endpoint, if it carries one.
    static func ipString(from endpoint: Network.NWEndpoint?) -> String? {
        guard case let .hostPort(host, _)? = endpoint else { return nil }
        switch host {
        case .ipv4(let a): return "\(a)"
        case .ipv6(let a): return "\(a)"
        case .name(let n, _): return n.lowercased()
        @unknown default: return nil
        }
    }
}
