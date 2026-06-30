// FilterDataProvider.swift — Phase E2 content-filter system extension (the robustness floor).
// Compile-verified against the macOS 26.2 SDK on 2026-06-27. NOT yet a build target — see README.
//
// Role: a browser-independent allow/drop/pause verdict per network flow, covering every
// browser AND non-browser app at once. It sees IP + TLS-SNI host (remoteHostname is nil for
// Chrome/Chromium → pair with DNSProxyProvider's name->IP map). The engine stays the brain:
// this only RENDERS SessionEngine.decide(.site(host)) as a NEFilterNewFlowVerdict.
import Foundation
import NetworkExtension
import Network

final class FilterDataProvider: NEFilterDataProvider {

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        // NEVER-STUCK: read the session end-time from the shared app group and schedule a
        // self-disable at T, so blocking can never outlive the session even if the UI dies.
        // Reconcile against the app group on every (re)start. TODO: app-group plumbing.
        completionHandler(nil)
    }

    override func stopFilter(with reason: NEProviderStopReason,
                             completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    // DEV BLAST-RADIUS GUARD (ADR-0003, site-side) — "let's not kill my computer."
    // The verdict DEFAULTS to .allow(); only these domains are even *eligible* to be
    // blocked while developing. So a bug, an unknown host, or Chrome's IP-only flow all
    // bias to ALLOW — the over-block radius is provably ≤ these domains (+ subdomains,
    // minus the auth carve-out). Loosen deliberately, never by default.
    // youtube.com is deferred for now — its Google-SSO redirect hop is the one that can
    // break the dev's own login; it slots back in later behind the auth carve-out below.
    private static let devBlockableDomains: Set<String> =
        ["x.com", "instagram.com", "facebook.com"]

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard let socket = flow as? NEFilterSocketFlow,
              let host = socket.remoteHostname?.lowercased()
        else { return .allow() }                       // not a socket / unidentified host → ALLOW
        let app = flow.sourceAppAuditToken             // per-app attribution (unused in the stub)
        _ = app

        // 1) auth/plumbing is supreme — "gate consumption, pass plumbing" (PHASE-E.md §5).
        //    accounts.youtube.com / login.* always pass, so a YouTube block never breaks Google SSO.
        if isAuthHost(host) { return .allow() }
        // 2) dev guard: anything outside the armed set is always allowed (default-open).
        guard isBlockable(host) else { return .allow() }
        // 3) only now ask the engine (the single brain) and render its decision.
        switch decide(host: host, endpoint: socket.remoteFlowEndpoint) {
        case .open:  return .allow()
        case .block: return .drop()
        case .wait:  return .pause()   // hold; the app renders the warm card, then resumes / expires.
        }
    }

    private func isBlockable(_ host: String) -> Bool {
        Self.devBlockableDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    private func isAuthHost(_ host: String) -> Bool {   // never block identity/auth plumbing
        ["accounts.", "login.", "auth.", "oauth", "sso.", "signin."].contains { host.hasPrefix($0) }
    }

    // MARK: - engine bridge (TODO: XPC / app-group query to the running SessionEngine)
    private enum Decision { case open, wait, block }
    private func decide(host: String, endpoint: Network.NWEndpoint?) -> Decision {
        // STUB: the real impl asks the app (the single brain) over XPC, or reads a snapshot of
        // the current session's lane from the shared app group. Default fail-OPEN (never trap).
        return .open
    }
}
