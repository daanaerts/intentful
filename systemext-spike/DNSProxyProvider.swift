// DNSProxyProvider.swift — Phase E2 DNS-proxy system extension (the name oracle).
// Compile-verified against the macOS 26.2 SDK on 2026-06-27. NOT yet a build target — see README.
//
// Role: see every classic-DNS query (pre-encryption) and build the hostname->IP map so the
// content filter can judge Chrome's IP-only flows by DOMAIN. Also where we NXDOMAIN off-lane
// names and drop known DoH endpoints to keep names visible (force browsers off their own DoH).
import Foundation
import NetworkExtension

final class DNSProxyProvider: NEDNSProxyProvider {

    override func startProxy(options: [String: Any]?,
                             completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
    }

    override func stopProxy(with reason: NEProviderStopReason,
                            completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        // TODO: read the DNS query, record name->IP for the filter's map, forward upstream
        // (or answer NXDOMAIN for off-lane names). Returning false lets the flow proceed
        // unhandled by us (fail-open).
        return false
    }
}
