import SwiftUI
import AppKit
import IntentfulCore

// MARK: - Favicons (ADR-0005 amendment: sites get their real favicon when one resolves)

/// Site favicons, fetched **directly from each site** — never via a third-party
/// aggregator (Google/DDG): the block list is the user's most sensitive list and
/// must not leak as a whole to anyone. Privacy guards:
/// - an **ephemeral** `URLSession` (no cookies, no history, no shared cache), so a
///   favicon GET can't be tied to the user's browsing identity;
/// - an **on-disk cache** so each host is fetched at most once, then served locally;
/// - everything is **async + best-effort**: a site shows the globe glyph until (and
///   unless) an icon resolves, and offline / 404 / non-image just stays the globe.
///
/// `@MainActor` because it publishes into SwiftUI and hands back `NSImage`s; the
/// network itself runs on `URLSession`'s own queues across the `await`.
@MainActor
public final class FaviconStore: ObservableObject {
    public static let shared = FaviconStore()

    @Published private var cache: [String: NSImage] = [:]
    private var failed: Set<String> = []     // hosts with no usable icon — don't refetch this launch
    private var inFlight: Set<String> = []

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        cfg.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intentful)"]
        return URLSession(configuration: cfg)
    }()

    private lazy var cacheDir: URL? = {
        let fm = FileManager.default
        guard let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("eu.intentful/favicons", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {}

    /// The cached favicon for `host`, if one has resolved. Pure read — safe to call
    /// from a SwiftUI `body`. Returns nil until `prefetch` lands one (→ globe glyph).
    public func cached(_ host: String) -> NSImage? {
        cache[TargetMatcher.normalizedHost(host)]
    }

    /// Ensure a favicon for `host` is loaded — disk first, then a direct fetch.
    /// Idempotent and cheap to call repeatedly; drive it from a view's `.task`.
    public func prefetch(_ host: String) async {
        let key = TargetMatcher.normalizedHost(host)
        guard key.contains("."), !key.contains(" ") else { return }   // a real domain, not free text
        if cache[key] != nil || failed.contains(key) || inFlight.contains(key) { return }
        inFlight.insert(key)
        defer { inFlight.remove(key) }

        if let img = loadFromDisk(key) { cache[key] = img; return }
        if let (img, data) = await fetch(host: key) {
            cache[key] = img
            saveToDisk(key, data)
        } else {
            failed.insert(key)
        }
    }

    // MARK: Fetch

    /// Try the conventional `/favicon.ico` first (cheap, present for most sites);
    /// only if that yields nothing do we pull the homepage and read its declared
    /// `<link rel="…icon…">` — which also catches higher-res `apple-touch-icon`s.
    private func fetch(host: String) async -> (NSImage, Data)? {
        if let url = URL(string: "https://\(host)/favicon.ico"),
           let hit = await image(from: url) { return hit }
        if let declared = await iconURLFromHTML(host: host),
           let hit = await image(from: declared) { return hit }
        return nil
    }

    private func image(from url: URL) async -> (NSImage, Data)? {
        // App Transport Security blocks plain-http loads, and many sites still declare
        // their icon over http — upgrade to https so those resolve instead of failing.
        var url = url
        if url.scheme == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            if let upgraded = c.url { url = upgraded }
        }
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !data.isEmpty, let img = NSImage(data: data), img.size.width > 0
        else { return nil }
        return (img, data)
    }

    /// Pull the homepage `<head>` and pick the best declared icon link.
    private func iconURLFromHTML(host: String) async -> URL? {
        guard let page = URL(string: "https://\(host)/"),
              let (data, resp) = try? await session.data(from: page),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        // Only need the head; bound the bytes we scan and decode leniently.
        let slice = data.prefix(256_000)
        guard let html = String(data: slice, encoding: .utf8)
                ?? String(data: slice, encoding: .isoLatin1) else { return nil }
        return Self.bestIconHref(in: html, base: page)
    }

    /// Scan `<link …>` tags for icon hrefs, preferring `apple-touch-icon`, then a
    /// declared size ≥ 64px, then any `icon`. Resolves relative hrefs against `base`.
    static func bestIconHref(in html: String, base: URL) -> URL? {
        guard let linkRE = try? NSRegularExpression(
            pattern: "<link\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return nil }
        let ns = html as NSString
        var best: (rank: Int, url: URL)?
        linkRE.enumerateMatches(in: html, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let tag = ns.substring(with: m.range)
            guard let rel = attr("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  let href = attr("href", in: tag), !href.isEmpty,
                  let url = URL(string: href, relativeTo: base)?.absoluteURL else { return }
            let rank: Int
            if rel.contains("apple-touch") { rank = 3 }
            else if let s = attr("sizes", in: tag),
                    let dim = Int(s.lowercased().split(separator: "x").first.map(String.init) ?? ""),
                    dim >= 64 { rank = 2 }
            else { rank = 1 }
            if best == nil || rank > best!.rank { best = (rank, url) }
        }
        return best?.url
    }

    private static func attr(_ name: String, in tag: String) -> String? {
        guard let re = try? NSRegularExpression(
            pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']", options: .caseInsensitive
        ) else { return nil }
        let ns = tag as NSString
        guard let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    // MARK: Disk cache

    private func cacheFile(_ key: String) -> URL? {
        guard let dir = cacheDir else { return nil }
        let safe = key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
        return dir.appendingPathComponent(String(safe) + ".img")
    }

    private func loadFromDisk(_ key: String) -> NSImage? {
        guard let f = cacheFile(key), let data = try? Data(contentsOf: f),
              let img = NSImage(data: data) else { return nil }
        return img
    }

    private func saveToDisk(_ key: String, _ data: Data) {
        guard let f = cacheFile(key) else { return }
        try? data.write(to: f, options: .atomic)
    }
}

// MARK: - Site glyphs

/// A site's favicon when one has resolved, else the globe glyph — the single place
/// a *fixed-size* site mark is decided, so every bespoke globe-well (settings list,
/// inline chips, omni rows) matches. `size` is the globe's point size; the favicon
/// renders a touch larger to fill the well it sits in. (ADR-0005)
struct SiteGlyph: View {
    let host: String
    var size: CGFloat = 16
    var tint: Color = Theme.ink2
    @ObservedObject private var favicons = FaviconStore.shared

    var body: some View {
        Group {
            if let img = favicons.cached(host) {
                Image(nsImage: img).resizable().interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 1.25, height: size * 1.25)
                    .clipShape(RoundedRectangle(cornerRadius: max(2, size * 0.16), style: .continuous))
            } else {
                Image(systemName: "globe")
                    .font(.system(size: size, weight: .regular))
                    .foregroundStyle(tint)
            }
        }
        .task(id: host) { await favicons.prefetch(host) }
    }
}

/// A site rendered as a full icon **tile** (paper-inset well + favicon, or globe),
/// sized by its parent `.frame()`. This is the site arm of `AppIcon`, so sites that
/// flow through `AppIcon(target:)` — the lane grids, the island wall/gray block —
/// get their favicon with no per-call-site change. (ADR-0005)
struct SiteTileIcon: View {
    let host: String
    @ObservedObject private var favicons = FaviconStore.shared

    var body: some View {
        ZStack {
            Theme.tile
            if let img = favicons.cached(host) {
                Image(nsImage: img).resizable().interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(4)
            } else {
                Image(systemName: "globe").resizable().aspectRatio(contentMode: .fit)
                    .fontWeight(.regular)
                    .foregroundStyle(Theme.ink2)
                    .padding(7)
            }
        }
        .task(id: host) { await favicons.prefetch(host) }
    }
}
