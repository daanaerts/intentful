// DNSProxyProvider.swift — Phase E2 DNS-proxy system extension (the name oracle).
// Compile-verified against the macOS 26.2 SDK. Wired to IPNameMap 2026-07-01; the UDP forwarding
// path is real but VM-unvalidated (marked below) — not yet an Xcode build target.
//
// Role: see every classic-DNS query (pre-encryption) and build the host→IP map (IPNameMap) so the
// content filter can judge Chrome's IP-only flows by DOMAIN. Forwards each query upstream and
// mines the answer for A/AAAA records. (Off-lane NXDOMAIN + DoH-endpoint drops are a later tactic
// — see PHASE-E §3; this slice does the name-learning half, which is what unblocks Chrome.)
//
// Dependency-free by design; the engine stays the brain (this never decides policy — it only
// records names for the filter to judge).
import Foundation
import NetworkExtension
import Network

final class DNSProxyProvider: NEDNSProxyProvider {

    /// Upstream classic-DNS resolver to forward to. Cloudflare by default; override for the VM.
    private static let upstream: (host: String, port: UInt16) = {
        let env = ProcessInfo.processInfo.environment["INTENTFUL_DNS_UPSTREAM"]
        if let env, let colon = env.lastIndex(of: ":"),
           let p = UInt16(env[env.index(after: colon)...]) {
            return (String(env[..<colon]), p)
        }
        return ("1.1.1.1", 53)
    }()

    override func startProxy(options: [String: Any]?,
                             completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
    }

    override func stopProxy(with reason: NEProviderStopReason,
                            completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        // We only proxy UDP DNS (the classic path). TCP DNS / anything else → let it pass
        // unhandled (fail-open; we're a name oracle, not a chokepoint).
        guard let udp = flow as? NEAppProxyUDPFlow else { return false }
        udp.open(withLocalEndpoint: nil) { [weak self] error in
            guard error == nil else { udp.closeReadWithError(error); udp.closeWriteWithError(error); return }
            self?.pump(udp)
        }
        return true
    }

    // MARK: - UDP DNS pump (query → upstream → answer back), mining A/AAAA into IPNameMap.
    // ⚠️ VM-UNVALIDATED: the read/forward/write loop compiles and follows the NEAppProxyUDPFlow
    // contract, but the live datagram plumbing must be exercised in the Tart VM before trusting.

    private func pump(_ udp: NEAppProxyUDPFlow) {
        udp.readDatagrams { [weak self] datagrams, endpoints, error in
            guard let self, let datagrams, let endpoints, error == nil, !datagrams.isEmpty else {
                udp.closeReadWithError(error); udp.closeWriteWithError(error); return
            }
            // Forward each query upstream; write the answer back to the app on the SAME remote it
            // asked (kept inline so the app-side endpoint type is inferred — `NWEndpoint` is
            // ambiguous between the Network and deprecated NetworkExtension modules if named).
            for (query, appRemote) in zip(datagrams, endpoints) {
                let conn = NWConnection(
                    host: Network.NWEndpoint.Host(Self.upstream.host),
                    port: Network.NWEndpoint.Port(rawValue: Self.upstream.port)!,
                    using: .udp)
                conn.stateUpdateHandler = { state in
                    if case .ready = state {
                        conn.send(content: query, completion: .contentProcessed { _ in
                            conn.receiveMessage { data, _, _, _ in
                                if let data {
                                    Self.mineAnswers(data)                              // learn name→IP
                                    udp.writeDatagrams([data], sentBy: [appRemote]) { _ in }  // reply
                                }
                                conn.cancel()
                            }
                        })
                    } else if case .failed = state {
                        conn.cancel()
                    }
                }
                conn.start(queue: Self.forwardQueue)
            }
            self.pump(udp)   // keep reading this flow
        }
    }
    private static let forwardQueue = DispatchQueue(label: "eu.intentful.dnsproxy.forward")

    // MARK: - minimal DNS answer parser (A + AAAA records → IPNameMap)
    // Just enough to pull (name, IP) pairs out of a standard response; anything unexpected is
    // skipped (best-effort — a parse miss only means one flow stays IP-only, i.e. allowed).

    static func mineAnswers(_ packet: Data) {
        let b = [UInt8](packet)
        guard b.count > 12 else { return }
        let qd = Int(b[4]) << 8 | Int(b[5])
        let an = Int(b[6]) << 8 | Int(b[7])
        guard an > 0 else { return }
        var i = 12
        // skip the question section
        for _ in 0..<qd {
            guard let after = skipName(b, i) else { return }
            i = after + 4   // QTYPE(2) + QCLASS(2)
        }
        // read answers
        for _ in 0..<an {
            guard let afterName = skipName(b, i) else { return }
            var p = afterName
            guard p + 10 <= b.count else { return }
            let type = Int(b[p]) << 8 | Int(b[p+1])
            let rdlen = Int(b[p+8]) << 8 | Int(b[p+9])
            p += 10
            guard p + rdlen <= b.count else { return }
            if type == 1, rdlen == 4 {                       // A
                let ip = "\(b[p]).\(b[p+1]).\(b[p+2]).\(b[p+3])"
                if let name = decodeName(b, at: i) { IPNameMap.record(host: name, ip: ip) }
            } else if type == 28, rdlen == 16 {              // AAAA
                let ip = ipv6String(Array(b[p..<p+16]))
                if let name = decodeName(b, at: i) { IPNameMap.record(host: name, ip: ip) }
            }
            i = p + rdlen
        }
    }

    /// Advance past a (possibly compressed) domain name, returning the index just after it.
    private static func skipName(_ b: [UInt8], _ start: Int) -> Int? {
        var i = start
        while i < b.count {
            let len = Int(b[i])
            if len == 0 { return i + 1 }
            if len & 0xC0 == 0xC0 { return i + 2 }           // compression pointer ends the name
            i += 1 + len
        }
        return nil
    }

    /// Decode a domain name (following one level of compression pointer) into dotted lowercase.
    private static func decodeName(_ b: [UInt8], at start: Int) -> String? {
        var labels: [String] = []
        var i = start
        var hops = 0
        while i < b.count, hops < 128 {
            let len = Int(b[i])
            if len == 0 { break }
            if len & 0xC0 == 0xC0 {
                guard i + 1 < b.count else { return nil }
                i = (len & 0x3F) << 8 | Int(b[i+1]); hops += 1; continue
            }
            guard i + 1 + len <= b.count else { return nil }
            labels.append(String(decoding: b[(i+1)..<(i+1+len)], as: UTF8.self))
            i += 1 + len
        }
        return labels.isEmpty ? nil : labels.joined(separator: ".").lowercased()
    }

    private static func ipv6String(_ bytes: [UInt8]) -> String {
        stride(from: 0, to: 16, by: 2)
            .map { String(format: "%x", Int(bytes[$0]) << 8 | Int(bytes[$0+1])) }
            .joined(separator: ":")
    }
}
