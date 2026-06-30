import Foundation
import AppKit
import IntentfulCore

/// The real installed apps, as Targets keyed by bundle identifier — the grounding
/// set we hand the model and the picker so nothing is hallucinated.
///
/// `@MainActor` because it touches AppKit (`NSWorkspace`) and holds mutable
/// `static` caches (`iconCache`/`nameIndex`); main-actor isolation makes those
/// caches race-free without a lock. All callers (the view model, the icon view,
/// the snapshot tool) are already on the main actor.
@MainActor
public enum AppCatalog {
    public static func installed(limit: Int = 80) -> [Target] {
        let fm = FileManager.default
        var seen = Set<String>()
        var out: [Target] = []
        let dirs = ["/Applications", "/Applications/Utilities",
                    "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications"]
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items.sorted() where item.hasSuffix(".app") {
                let name = String(item.dropLast(4))
                let bundleID = Bundle(path: dir + "/" + item)?.bundleIdentifier
                    ?? "app." + name.lowercased().replacingOccurrences(of: " ", with: "")
                if seen.insert(bundleID).inserted {
                    out.append(.app(bundleID: bundleID, name: name))
                    if out.count >= limit { return out }
                }
            }
        }
        return out
    }

    private static var iconCache: [String: NSImage] = [:]
    private static var nameIndex: [String: String]?   // lowercased app name → bundleID

    /// The real macOS icon for an app target (cached). nil for sites/unknown.
    /// Resolves by bundle id, falling back to the app's display name so lane
    /// targets persisted without a bundle id (older sessions, model-proposed
    /// name-only apps) still get their real icon instead of a monogram.
    public static func icon(for target: Target) -> NSImage? {
        guard target.type == .app else { return nil }
        let cacheKey = target.bundleID ?? "name:" + target.name.lowercased()
        if let cached = iconCache[cacheKey] { return cached }
        guard let url = appURL(for: target) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[cacheKey] = image
        return image
    }

    /// Resolve an installed app's URL from a target: by bundle id first, then by
    /// matching the display name against the installed catalog.
    private static func appURL(for target: Target) -> URL? {
        if let bundleID = target.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url
        }
        guard let bundleID = bundleID(forName: target.name) else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    /// The real bundle id for an app's display name (cached index over installed apps).
    public static func bundleID(forName name: String) -> String? {
        if nameIndex == nil {
            var idx: [String: String] = [:]
            for t in installed(limit: 1000) where t.bundleID != nil {
                idx[t.name.lowercased()] = t.bundleID
            }
            nameIndex = idx
        }
        return nameIndex?[name.lowercased()]
    }

    /// Known web browsers — websites only become a "lane" concept once one is in
    /// the session (no browser → no per-site choice to make).
    public static let browserBundleIDs: Set<String> = [
        "com.apple.safari", "com.google.chrome", "company.thebrowser.browser",
        "com.brave.browser", "org.mozilla.firefox", "com.microsoft.edgemac",
        "com.operasoftware.opera", "com.vivaldi.vivaldi", "ai.perplexity.comet",
        "com.google.chrome.canary", "org.chromium.chromium",
    ]
    public static func isBrowser(_ target: Target) -> Bool {
        if let b = target.bundleID?.lowercased(), browserBundleIDs.contains(b) { return true }
        let n = target.name.lowercased()
        return ["safari", "chrome", "arc", "brave", "firefox", "edge", "opera", "vivaldi", "chromium"]
            .contains { n.contains($0) }
    }

    /// Apps currently open — a strong "relevant / most-used right now" signal.
    public static func runningApps() -> [Target] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundleID = app.bundleIdentifier else { return nil }
                return Target.app(bundleID: bundleID, name: app.localizedName ?? bundleID)
            }
    }
}

/// A small curated set of common sites to ground the model + offer in the picker.
public enum SiteCatalog {
    public static let common: [Target] = [
        "github.com", "docs.google.com", "mail.google.com", "calendar.google.com", "figma.com",
        "linear.app", "notion.so", "stackoverflow.com", "developer.apple.com", "localhost",
        "youtube.com", "x.com", "reddit.com", "instagram.com", "tiktok.com", "facebook.com",
        "news.ycombinator.com", "wikipedia.org", "netflix.com", "amazon.com",
    ].map { Target(type: .site, name: $0) }
}
