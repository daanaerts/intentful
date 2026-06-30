import Foundation

// MARK: - MCP privacy stance + the append-only audit row (MCP-GATE Phase 0; UI in Phase 5)
//
// The whole pitch rests on this being legible. The ONLY privacy leak surface is a
// tool's RETURN value — everything Claude *sends* was already in its context. So the
// audit records, verbatim, what crossed in and out per MCP exchange, and the privacy
// stance governs what the RETURN is allowed to contain.

/// How much the MCP tools may RETURN to Claude. Not a dial — two stances (same ethos
/// as ADR-0017 "lists, not sliders"). Default `.onDeviceOnly`.
public enum MCPPrivacy: String, Codable, Sendable, Equatable, CaseIterable {
    case onDeviceOnly      // Tier 0 (default): returns only a terse verdict; the intent text never crosses
    case claudeReadsIntent // Tier 1 (opt-in): Claude reads the intent so the stronger model self-aligns/coaches

    /// The integer the relay-facing `status.json` carries (it never sees the enum).
    public var tier: Int { self == .onDeviceOnly ? 0 : 1 }
}

/// Which MCP tool an exchange was.
public enum MCPTool: String, Codable, Sendable, Equatable, CaseIterable {
    case checkAlignment, parkVector, intentStatus
}

/// One MCP exchange, recorded verbatim for the "what crossed" inspector. `inbound` =
/// what Claude said it was doing (already in its context); `outbound` = exactly what
/// we returned (the only leak surface). `crossedIntent` marks a row where the intent
/// text was in the return (only possible under Tier 1) — frozen at write time so a
/// later toggle never rewrites history.
public struct MCPExchange: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var when: Date
    public var tool: MCPTool
    public var inbound: String
    public var outbound: String
    public var privacy: MCPPrivacy
    public var crossedIntent: Bool

    public init(id: UUID = UUID(), when: Date, tool: MCPTool, inbound: String,
                outbound: String, privacy: MCPPrivacy, crossedIntent: Bool) {
        self.id = id
        self.when = when
        self.tool = tool
        self.inbound = inbound
        self.outbound = outbound
        self.privacy = privacy
        self.crossedIntent = crossedIntent
    }

    // Tolerant decode — loss-resistant like the rest of the store; an unknown enum
    // rawValue falls back to a safe default so a row written by another build still loads.
    private enum CodingKeys: String, CodingKey {
        case id, when, tool, inbound, outbound, privacy, crossedIntent
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        when = try c.decodeIfPresent(Date.self, forKey: .when) ?? Date(timeIntervalSince1970: 0)
        tool = (try? c.decode(MCPTool.self, forKey: .tool)) ?? .checkAlignment
        inbound = try c.decodeIfPresent(String.self, forKey: .inbound) ?? ""
        outbound = try c.decodeIfPresent(String.self, forKey: .outbound) ?? ""
        privacy = (try? c.decode(MCPPrivacy.self, forKey: .privacy)) ?? .onDeviceOnly
        crossedIntent = try c.decodeIfPresent(Bool.self, forKey: .crossedIntent) ?? false
    }
}
