import Foundation

// intentful-bridge — Chrome / Safari Native Messaging host (Phase E1 "engine bridge").
//
// PERSISTENT transport. The macOS app (the single brain) writes the focus session's lane to
// `lane.json`; this host pushes that lane to the browser extension **on connect and whenever
// the file changes**, so the browser updates live — start a session and it blocks instantly.
//
// Wire format: 4-byte length (native byte order — LE on macOS) + UTF-8 JSON, on stdin
// (requests) and stdout (pushes). stdout carries framed messages ONLY (diagnostics → stderr).

let laneURL: URL = {
    if let p = ProcessInfo.processInfo.environment["INTENTFUL_LANE"], !p.isEmpty {
        return URL(fileURLWithPath: p)
    }
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("intentful", isDirectory: true)
        .appendingPathComponent("lane.json")
}()

// Everything that touches `lastKey` / writes a push runs on this serial queue (no races).
let pushQueue = DispatchQueue(label: "intentful.bridge.push")
let outLock = DispatchQueue(label: "intentful.bridge.out")

func readExactly(_ n: Int) -> Data? {
    var buf = Data()
    while buf.count < n {
        let chunk = FileHandle.standardInput.readData(ofLength: n - buf.count)
        if chunk.isEmpty { return nil }            // EOF → browser closed the port
        buf.append(chunk)
    }
    return buf
}

func readMessage() -> Data? {
    guard let header = readExactly(4) else { return nil }
    let b = [UInt8](header)
    let len = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24  // little-endian
    if len == 0 || len > 64 * 1024 * 1024 { return nil }
    return readExactly(Int(len))
}

func send(_ object: [String: Any]) {
    guard let payload = try? JSONSerialization.data(withJSONObject: object) else { return }
    let n = UInt32(payload.count)
    var frame = Data([UInt8(n & 0xff), UInt8(n >> 8 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 24 & 0xff)])
    frame.append(payload)
    outLock.sync { FileHandle.standardOutput.write(frame) }
}

// Self-expiry TTL: if the app's heartbeat is older than this, treat the session as over and
// LIFT blocking — a crash/force-quit can never leave the browser stuck. Override via INTENTFUL_TTL.
let ttl: Double = Double(ProcessInfo.processInfo.environment["INTENTFUL_TTL"] ?? "") ?? 45

// The lane the extension should render: raw `focusing` gated by the TTL, heartbeat stripped.
func effectiveLane() -> [String: Any] {
    guard let data = try? Data(contentsOf: laneURL),
          let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return ["focusing": false, "block": [], "authAllow": [], "intent": ""] }
    let focusing = (raw["focusing"] as? Bool) ?? false
    let heartbeat = (raw["heartbeat"] as? Double) ?? 0
    let fresh = (Date().timeIntervalSince1970 - heartbeat) < ttl
    return [
        "focusing": focusing && fresh,   // honest session state (drives the block-page re-anchor)
        // Block-list walls are ALWAYS-ON (ADR-0019): gated by freshness, NOT by `focusing` — they
        // hold idle too. A dead app (stale heartbeat) still empties them → fail-OPEN (never-stuck).
        "block": fresh ? (raw["block"] ?? []) : [],
        "walls": fresh ? (raw["walls"] ?? []) : [],
        "authAllow": raw["authAllow"] ?? [],
        "intent": raw["intent"] ?? "",
    ]
}

// Push the lane — deduped so an unrelated write in the same dir (e.g. state.json) is a no-op.
var lastKey = ""
func pushLane(force: Bool = false) {       // always called on pushQueue
    let lane = effectiveLane()
    let key = (try? JSONSerialization.data(withJSONObject: lane, options: [.sortedKeys]))
        .flatMap { String(data: $0, encoding: .utf8) } ?? ""
    if !force && key == lastKey { return }
    lastKey = key
    send(["type": "lane", "lane": lane])
}

// Watch the lane file's DIRECTORY (atomic writes replace the inode, so the file fd is stale —
// the directory is what reliably signals the change).
var dirSource: DispatchSourceFileSystemObject?
func startWatching() {
    let dir = laneURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fd = open(dir.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let src = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: pushQueue)
    src.setEventHandler { pushLane() }
    src.setCancelHandler { close(fd) }
    src.resume()
    dirSource = src
}

// Keep the extension's MV3 service worker awake (resets its ~30s idle timer) so live pushes are
// actually received; without it the worker sleeps, the port closes, and changes are missed.
let keepalive = DispatchSource.makeTimerSource(queue: pushQueue)
func startKeepalive() {
    keepalive.schedule(deadline: .now() + 20, repeating: 20)
    keepalive.setEventHandler { send(["type": "ping"]) }
    keepalive.resume()
}

// Re-evaluate the TTL on a cadence so expiry is PUSHED even when the file stops changing —
// i.e. the app crashed (no more writes), and this is what lifts the block. Deduped, so it's a
// no-op while the heartbeat stays fresh.
let staleTimer = DispatchSource.makeTimerSource(queue: pushQueue)
func startStaleCheck() {
    staleTimer.schedule(deadline: .now() + 2, repeating: 2)
    staleTimer.setEventHandler { pushLane() }
    staleTimer.resume()
}

// Read loop: any request from the extension → push the current lane. EOF = port closed → exit.
DispatchQueue.global().async {
    while readMessage() != nil { pushQueue.async { pushLane(force: true) } }
    exit(0)
}

pushQueue.async { pushLane(force: true) }   // push immediately on connect
startWatching()
startKeepalive()
startStaleCheck()
dispatchMain()
