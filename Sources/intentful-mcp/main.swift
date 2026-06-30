import Foundation
import IntentfulCore

// intentful-mcp — the Model Context Protocol relay (MCP-GATE Phase 4).
//
// A DUMB, network-free, intent-free relay between a Claude client (Claude Code is the
// beachhead) and the intentful app. It speaks newline-delimited JSON-RPC 2.0 over stdio
// (NOT the 4-byte length framing intentful-bridge uses — MCP stdio is line-delimited).
// It depends on IntentfulCore ONLY: no NaturalLanguage, no FoundationModels, no network.
// The on-device JUDGE runs in the app, never here, so the intent text never enters this
// process — the privacy claim is provable by construction (MCP-GATE §2.2).
//
// Transport invariants (verified against the 2025-11-25 spec):
//   • stdout carries ONLY framed JSON-RPC, one object per line, '\n'-terminated.
//   • all logging → stderr. JSONSerialization (no .prettyPrinted) never emits a raw 0x0A
//     inside a message (control chars in string values are escaped), so a message is one line.
//   • the read loop NEVER blocks: a tools/call dispatches to a worker so a ping mid-call
//     is still answered (the bridge's read-loop-dispatches-then-loops shape).

let pinnedProtocol = "2025-11-25"

// MARK: - Framing

let outLock = DispatchQueue(label: "intentful.mcp.out")
let work = DispatchQueue(label: "intentful.mcp.work", attributes: .concurrent)

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: []) else { return }
    var line = data
    line.append(0x0A)   // newline-delimited
    outLock.sync { FileHandle.standardOutput.write(line) }
}

func reply(id: Any?, result: [String: Any]) {
    var msg: [String: Any] = ["jsonrpc": "2.0", "result": result]
    if let id { msg["id"] = id }
    send(msg)
}

func replyError(id: Any?, code: Int, message: String) {
    var msg: [String: Any] = ["jsonrpc": "2.0", "error": ["code": code, "message": message]]
    if let id { msg["id"] = id }
    send(msg)
}

/// A tool RESULT (not a JSON-RPC error): a tool-execution problem returns isError:true so
/// the model can react. `structured` is the machine-readable mirror of the text token.
func toolResult(id: Any?, text: String, structured: [String: Any]? = nil, isError: Bool = false) {
    var result: [String: Any] = ["content": [["type": "text", "text": text]], "isError": isError]
    if let structured { result["structuredContent"] = structured }
    reply(id: id, result: result)
}

// MARK: - This client's identity (the new-thread presence sensor)

let clientPid = ProcessInfo.processInfo.processIdentifier
let clientCwd = FileManager.default.currentDirectoryPath
// Per-conversation on Claude Code (fresh server per project launch); per-connection elsewhere.
let clientSessionId = "mcp:\(clientCwd):pid-\(clientPid)"
var clientName = "mcp"

func iso8601(_ epoch: Double) -> String {
    let f = ISO8601DateFormatter()
    return f.string(from: Date(timeIntervalSince1970: epoch))
}

// MARK: - Method handlers

func handleInitialize(id: Any?, params: [String: Any]) {
    if let info = params["clientInfo"] as? [String: Any], let n = info["name"] as? String { clientName = n }
    // Negotiate: echo the client's version if we recognise it, else offer ours and let it decide.
    let supported: Set<String> = ["2025-11-25", "2025-06-18", "2025-03-26"]
    let clientVersion = params["protocolVersion"] as? String
    let version = (clientVersion.map(supported.contains) ?? false) ? clientVersion! : pinnedProtocol

    // Drop the presence sensor — silent. In v1 a bare session NEVER raises a fork; only an
    // actual check_alignment with task text interrupts (MCP-GATE §3 Phase 4 / R9).
    let now = Date().timeIntervalSince1970
    MCPFiles.write(MCPSession(clientSessionId: clientSessionId, clientName: clientName,
                              root: clientCwd, connectedAt: now, heartbeat: now),
                   to: MCPFiles.sessionName(clientSessionId))

    reply(id: id, result: [
        "protocolVersion": version,
        "capabilities": ["tools": ["listChanged": false]],
        "serverInfo": ["name": "intentful", "version": "0.1.0"],
        "instructions": """
        intentful gates focus sessions on-device. When a new task begins or the work changes \
        direction, call check_alignment before going deep. To keep an idea for later without \
        losing it — and without leaving what you're in — call park_vector; it comes back at a \
        natural seam. intent_status reports whether a session is active.
        """,
    ])
}

let toolsList: [[String: Any]] = [
    ["name": "check_alignment",
     "description": "Call at the start of a new task, or when the work changes direction, before going deep. Returns whether this task fits the current focus session. Pass one short line summarizing the task.",
     "inputSchema": ["type": "object",
                     "properties": ["task_summary": ["type": "string", "description": "one short line: what you're about to work on"]],
                     "required": ["task_summary"]]],
    ["name": "park_vector",
     "description": "Keep an idea for later without losing it, and without leaving what you're in. Captures the idea (and, if given, the half-written prompt verbatim) so it comes back at a natural seam.",
     "inputSchema": ["type": "object",
                     "properties": ["summary": ["type": "string", "description": "the idea, one line"],
                                    "prompt_draft": ["type": "string", "description": "optional: the half-typed prompt, captured verbatim"]],
                     "required": ["summary"]]],
    ["name": "intent_status",
     "description": "Whether a focus session is active right now, and when it started. Metadata only.",
     "inputSchema": ["type": "object", "properties": [:]]],
]

func freshStatus() -> MCPStatus? {
    guard let s = MCPFiles.read(MCPStatus.self, from: MCPFiles.statusFile),
          s.isFresh(now: Date().timeIntervalSince1970) else { return nil }
    return s
}

/// Poll for the app's verdict up to the deadline (judge latency only — NOT the human's
/// now/later, which happens on the island asynchronously). Returns nil on timeout → fail open.
func awaitReply(callId: String, until deadline: Date) -> MCPReply? {
    while Date() < deadline {
        if let r = MCPFiles.read(MCPReply.self, from: MCPFiles.replyName(callId)) { return r }
        usleep(40_000)   // 40ms
    }
    return nil
}

func handleCheckAlignment(id: Any?, args: [String: Any]) {
    let taskSummary = (args["task_summary"] as? String) ?? ""
    // Cheap gate read: no app / no active session / stale heartbeat → fail OPEN, <50ms.
    guard let status = freshStatus(), status.active else {
        return toolResult(id: id, text: "no active session", structured: ["active": false])
    }
    let callId = UUID().uuidString
    let deadline = Date().addingTimeInterval(MCPFiles.judgeTTL)
    let dropped = MCPFiles.write(
        MCPRequest(callId: callId, clientSessionId: clientSessionId, taskSummary: taskSummary,
                   createdAt: Date().timeIntervalSince1970, expiresAt: deadline.timeIntervalSince1970),
        to: MCPFiles.requestName(callId))
    guard dropped else { return toolResult(id: id, text: "continue", structured: ["verdict": "aligned"]) }

    let r = awaitReply(callId: callId, until: deadline)
    MCPFiles.delete(MCPFiles.requestName(callId))
    MCPFiles.delete(MCPFiles.replyName(callId))

    // verdict → the text token Claude reads. divergent ⇒ "continue" (the fork is the
    // human's; Claude proceeds). timeout (nil) ⇒ fail open. Token stays neutral.
    let verdict = r?.verdict ?? .aligned
    let token: String = (verdict == .aligned) ? "aligned" : "continue"
    var structured: [String: Any] = ["verdict": verdict.rawValue]
    if let c = r?.confidence { structured["confidence"] = c.rawValue }   // Tier 1 only (omitted in Tier 0)
    toolResult(id: id, text: token, structured: structured)
}

func handleParkVector(id: Any?, args: [String: Any]) {
    let summary = (args["summary"] as? String) ?? ""
    let prompt = (args["prompt_draft"] as? String) ?? ""
    guard !summary.isEmpty else { return toolResult(id: id, text: "need a summary", isError: true) }
    let park = ParkInbox(summary: summary, capturedPrompt: prompt, source: .claudeInitiated,
                         capturedAt: Date().timeIntervalSince1970)
    // Durable: only report "kept" once the bytes actually landed (the app reconciles this
    // file on launch, so a park dropped while the app is down is never lost — MCP-GATE R2).
    guard MCPFiles.write(park, to: MCPFiles.parkName(park.id.uuidString)) else {
        return toolResult(id: id, text: "couldn't keep it", isError: true)
    }
    toolResult(id: id, text: "kept", structured: ["kept": true])
}

func handleIntentStatus(id: Any?) {
    guard let status = freshStatus(), status.active else {
        return toolResult(id: id, text: "no active session", structured: ["active": false])
    }
    var structured: [String: Any] = ["active": true]
    if let started = status.startedAt { structured["started_at"] = iso8601(started) }
    if let intent = status.intent { structured["intent"] = intent }   // Tier 1 only
    toolResult(id: id, text: "active", structured: structured)
}

func handleToolCall(id: Any?, params: [String: Any]) {
    let name = (params["name"] as? String) ?? ""
    let args = (params["arguments"] as? [String: Any]) ?? [:]
    switch name {
    case "check_alignment": handleCheckAlignment(id: id, args: args)
    case "park_vector":     handleParkVector(id: id, args: args)
    case "intent_status":   handleIntentStatus(id: id)
    default:                toolResult(id: id, text: "unknown tool: \(name)", isError: true)
    }
}

// MARK: - Routing

func route(_ obj: [String: Any]) {
    let id = obj["id"]
    guard let method = obj["method"] as? String else { return }   // a response we don't expect
    let params = (obj["params"] as? [String: Any]) ?? [:]
    switch method {
    case "initialize":               handleInitialize(id: id, params: params)
    case "notifications/initialized": break   // notification — no reply
    case "tools/list":               reply(id: id, result: ["tools": toolsList])
    case "ping":                     reply(id: id, result: [:])
    case "tools/call":
        // The ONLY potentially-slow path (the judge poll) — dispatch it so the read loop
        // stays free to answer ping / other requests. JSON-RPC allows out-of-order replies.
        work.async { handleToolCall(id: id, params: params) }
    default:
        if id != nil { replyError(id: id, code: -32601, message: "method not found: \(method)") }
    }
}

// MARK: - Read loop (one JSON object per line; EOF = client closed → exit)

// If the client disconnects while a worker is mid-write, a raw write to the closed pipe
// would raise SIGPIPE and kill us before the EOF cleanup runs (m2). Ignore it; the write
// fails harmlessly and the read loop hits EOF, taking the clean exit path.
signal(SIGPIPE, SIG_IGN)

while let line = readLine(strippingNewline: true) {
    if line.isEmpty { continue }
    guard let data = line.data(using: .utf8),
          let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        log("skipped a non-JSON line"); continue
    }
    route(obj)
}
// Client closed stdin. Let any in-flight tool calls finish (a concurrent-queue barrier
// drains all prior async work), then tidy our presence sensor and exit.
work.sync(flags: .barrier) {}
MCPFiles.delete(MCPFiles.sessionName(clientSessionId))
exit(0)
