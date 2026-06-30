import Foundation

/// Persists state as pretty-printed, sorted JSON so it can be inspected (and
/// diffed) straight from the filesystem — the agent-friendly "settings you can read".
public struct StateStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("intentful", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    public func load() -> PersistedState {
        guard let data = try? Data(contentsOf: url) else { return .initial }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(PersistedState.self, from: data)
        } catch {
            // Never silently discard a user's history/settings. Preserve the
            // unreadable file beside the original so it can be inspected or
            // recovered, then start fresh.
            backUpUnreadableFile()
            return .initial
        }
    }

    /// Move an undecodable state file aside (e.g. `state.corrupt-1750000000.json`)
    /// so the next save writes a clean one without overwriting the bad data.
    private func backUpUnreadableFile() {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingPathExtension()
            .appendingPathExtension("corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: backup)
    }

    public func save(_ state: PersistedState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(state).write(to: url, options: .atomic)
    }
}
