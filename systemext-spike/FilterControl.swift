// FilterControl.swift — Phase E2 container-app control plane (runs in the app, the brain).
// Compile-verified against the macOS 26.2 SDK on 2026-06-27. NOT yet a build target — see README.
//
// Installs/deactivates the system extensions and ATOMICALLY enables/disables filtering.
// The atomic, residue-free disable (isEnabled=false) is the cure for Freedom's "stuck on":
// no hosts file to restore, no proxy to revert, no VPN route to unstick.
import Foundation
import NetworkExtension
import SystemExtensions

enum FilterControl {
    static let filterExtID = "com.intentful.filter"
    static let dnsExtID    = "com.intentful.dnsproxy"

    // MARK: - install / deactivate (deactivate = the macOS-26 "Deletion Impossible" workaround)
    static func install(_ id: String, delegate: OSSystemExtensionRequestDelegate) {
        let req = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: id, queue: .main)
        req.delegate = delegate
        OSSystemExtensionManager.shared.submitRequest(req)
    }
    static func deactivate(_ id: String, delegate: OSSystemExtensionRequestDelegate) {
        let req = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: id, queue: .main)
        req.delegate = delegate
        OSSystemExtensionManager.shared.submitRequest(req)
    }

    // MARK: - atomic enable / disable
    static func enableFilter(completion: @escaping (Error?) -> Void) {
        let mgr = NEFilterManager.shared()
        mgr.loadFromPreferences { err in
            if let err { completion(err); return }
            let cfg = NEFilterProviderConfiguration()
            cfg.filterSockets = true
            cfg.filterPackets = false
            mgr.providerConfiguration = cfg
            mgr.localizedDescription = "intentful"
            mgr.isEnabled = true                       // engage
            mgr.saveToPreferences { completion($0) }   // triggers the "would like to filter" prompt (first run)
        }
    }
    static func disableFilter(completion: @escaping (Error?) -> Void) {
        let mgr = NEFilterManager.shared()
        mgr.loadFromPreferences { err in
            if let err { completion(err); return }
            mgr.isEnabled = false                      // instant, residue-free
            mgr.saveToPreferences { completion($0) }
        }
    }
    static func enableDNSProxy(completion: @escaping (Error?) -> Void) {
        let mgr = NEDNSProxyManager.shared()
        mgr.loadFromPreferences { err in
            if let err { completion(err); return }
            let proto = NEDNSProxyProviderProtocol()
            proto.providerBundleIdentifier = dnsExtID
            mgr.providerProtocol = proto
            mgr.localizedDescription = "intentful dns"
            mgr.isEnabled = true
            mgr.saveToPreferences { completion($0) }
        }
    }
}

final class InstallDelegate: NSObject, OSSystemExtensionRequestDelegate {
    func request(_ r: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {}
    func request(_ r: OSSystemExtensionRequest, didFailWithError error: Error) {}
    func requestNeedsUserApproval(_ r: OSSystemExtensionRequest) {}   // → guide user to System Settings
    func request(_ r: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }
}
