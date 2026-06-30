import Foundation
import AppKit
import IntentfulCore

/// Reads the on-device behavioural signals that ground the cold-start prior (Rung 1)
/// and packs them into pure `UsageCandidate`s for the resolver to rank. This is the
/// SYSTEM half of the prior — the `MDItem`/`NSWorkspace`/`Bundle` reads that
/// `IntentfulCore` is forbidden to do — kept next to `AppCatalog`.
///
/// The *ensemble*, never a single attribute (≈half of apps read a null use-count):
///   • `kMDItemUseCount`     — LaunchServices lifetime launches (launcher-independent,
///                             verified: a hidden `open -g -j` took Calculator null→1).
///   • `kMDItemLastUsedDate`  — recency.
///   • running apps           — relevant right now.
///   • `Settings.appUsage`    — our own activation counter (reliable from session 1).
/// Category per app: the curated table first (`IntentCategory.hint`), then the app's
/// declared `LSApplicationCategoryType`. Everything degrades gracefully to nil/0.
///
/// Threading: the per-app metadata reads (hundreds of synchronous Spotlight + Info.plist
/// hits) are `nonisolated`, so the caller warms them on a background task — never on the
/// main actor during typing. Only the running-apps snapshot is taken on the main actor
/// and passed in as plain data.
///
/// Privacy: all reads are local metadata; nothing is transmitted. No Full Disk Access
/// or prompt is needed for app use-count (it's LaunchServices, not Spotlight search).
/// Browser history (the *site* cold-start prior) is a later channel (ADR-0015); this
/// reader is apps only.
public enum UsageSignals {
    /// Build the cold-start candidate set. `installed` is `AppCatalog.installed(...)`;
    /// `appUsage` is `Settings.appUsage`; `running` is the lowercased bundle-id set of
    /// currently-running apps (snapshot it on the main actor via `runningBundleIDs()`).
    /// `nonisolated` so it can run off the main thread — the ~300 metadata reads must not
    /// block the UI. CLI tools (no `.app`) are invisible here by construction — the
    /// watch-loop learns those (handover Rung-1 DoD #4).
    public nonisolated static func candidates(installed: [Target], appUsage: [String: Int],
                                              running: Set<String>) -> [UsageCandidate] {
        let now = Date()
        return installed.compactMap { target in
            guard target.type == .app else { return nil }
            let url = appURL(for: target)
            let meta = url.map { metadata(at: $0, now: now) } ?? (useCount: 0, daysAgo: nil, lsCategory: nil)
            let category = IntentCategory.hint(forAppName: target.name)
                ?? IntentCategory.from(lsApplicationCategory: meta.lsCategory)
            let bid = target.bundleID?.lowercased()
            return UsageCandidate(
                target: target,
                category: category,
                useCount: meta.useCount,
                lastUsedDaysAgo: meta.daysAgo,
                running: bid.map(running.contains) ?? false,
                activationCount: target.bundleID.flatMap { appUsage[$0] } ?? 0
            )
        }
    }

    /// Snapshot the currently-running regular apps as a lowercased bundle-id set. Touches
    /// `NSWorkspace`, so take it on the main actor and hand it to `candidates`.
    @MainActor
    public static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleIdentifier?.lowercased() })
    }

    // MARK: - Reads (nonisolated: safe to run off the main actor)

    /// Read the Spotlight metadata for an app bundle. `NSMetadataItem` is the Foundation
    /// wrapper over `MDItem`; `value(forAttribute:)` takes any raw Spotlight key. Returns
    /// zeros/nil when the item or an attribute is absent (≈half of apps).
    nonisolated private static func metadata(at url: URL, now: Date) -> (useCount: Int, daysAgo: Double?, lsCategory: String?) {
        let item = NSMetadataItem(url: url)
        let useCount = (item?.value(forAttribute: "kMDItemUseCount") as? NSNumber)?.intValue ?? 0
        var daysAgo: Double?
        if let last = item?.value(forAttribute: "kMDItemLastUsedDate") as? Date {
            daysAgo = max(0, now.timeIntervalSince(last) / 86_400)   // clamp clock skew → never negative
        }
        // LSApplicationCategoryType lives in the Info.plist; read it straight (the
        // Spotlight attribute kMDItemAppStoreCategory is unreliable for non-MAS apps).
        let lsCategory = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        return (useCount, daysAgo, lsCategory)
    }

    /// Resolve an installed app's URL from its bundle id. Name-only / synthesized ids
    /// (apps `AppCatalog` couldn't read a real id for) simply don't resolve → no use-count,
    /// which is fine: the curated category hint still places them.
    nonisolated private static func appURL(for target: Target) -> URL? {
        guard let bid = target.bundleID else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)
    }
}
