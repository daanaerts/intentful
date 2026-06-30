import Foundation
import IntentfulCore
import IntentfulIntelligence

// The app side of the MCP relay IPC (MCP-GATE Phase 4). Watches the flat `mcp/` drop-dir
// (the same DispatchSource-on-a-directory idiom intentful-bridge uses for lane.json) and:
//   • `req_<callId>.json`  → run the on-device AlignmentJudge against the active intent,
//     raise the NON-BLOCKING fork on divergence, write `reply_<callId>.json` (the relay
//     reads it and returns to Claude). The intent text never leaves the app.
//   • `park_<uuid>.json`   → ingest the Claude-initiated keep (idempotent), then delete.
// Reconciles orphaned park_ files on launch FIRST (a park dropped while the app was down
// is never lost — brain_fry §4 / R2), then the watcher takes over. A 5s safety tick covers
// a missed fs event and reaps stale req_/reply_ (a crashed relay leaves at most one).

@MainActor
public final class MCPEventBridge {
    private weak var vm: SessionViewModel?
    private let judge = AlignmentJudge()
    private var dirSource: DispatchSourceFileSystemObject?
    private var tick: Timer?
    private var handled = Set<String>()   // callIds we've already started judging
    private var handledOrder: [String] = []   // insertion order, for bounded FIFO eviction

    public init(vm: SessionViewModel) { self.vm = vm }

    public func start() {
        try? FileManager.default.createDirectory(at: MCPFiles.dir(), withIntermediateDirectories: true)
        scan()                       // launch reconcile (park_ + any pending req_) before the watcher
        startWatching()
        let t = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }

    deinit { dirSource?.cancel(); tick?.invalidate() }

    private func startWatching() {
        let fd = open(MCPFiles.dir().path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
    }

    private func scan() {
        guard let vm else { return }

        // Durable park inbox → ingest + remove (idempotent by id, so a re-scan is safe).
        for name in MCPFiles.names(withPrefix: MCPFiles.parkPrefix) {
            if let inbox = MCPFiles.read(ParkInbox.self, from: name) { vm.ingestPark(inbox) }
            MCPFiles.delete(name)
        }

        // Alignment requests → judge each fresh one (off the read loop; the relay polls).
        for name in MCPFiles.names(withPrefix: MCPFiles.requestPrefix) {
            guard let req = MCPFiles.read(MCPRequest.self, from: name) else { MCPFiles.delete(name); continue }
            guard !handled.contains(req.callId) else { continue }
            handled.insert(req.callId); handledOrder.append(req.callId)
            if handledOrder.count > 512 {                    // FIFO-evict the OLDEST (long done; their req_ are gone)
                for id in handledOrder.prefix(256) { handled.remove(id) }   // — never the in-flight ones (M2)
                handledOrder.removeFirst(256)
            }
            Task { await self.handle(req, file: name) }
        }

        // SessionStart re-anchor nudges (Phase 4.5): a new Claude session opened. One-shot —
        // consume immediately. `raiseReanchor` self-gates (focusing + no fork already up), so
        // an idle session or a real capture fork in flight is a no-op.
        for name in MCPFiles.names(withPrefix: MCPFiles.spawnPrefix) {
            MCPFiles.delete(name)
            vm.raiseReanchor()
        }

        reapOrphans()
    }

    private func handle(_ req: MCPRequest, file: String) async {
        guard let vm else { return }
        let intent = vm.intentSummary
        let active = (vm.phase == .focusing || vm.phase == .expired) && !intent.isEmpty
        // The judge runs in-app (intent never crosses to the relay). Fail OPEN if the
        // session ended between the relay's gate-read and now.
        let result: AlignmentResult = active ? await judge.judge(req.taskSummary, against: intent) : .failOpen

        // Log the raw judgement FIRST so the entry exists for the now/later label (M1).
        vm.recordAlignment(req: req, result: result)
        // EDGE-TRIGGER: surface only on a genuine VEER (the on-track→off transition), not on
        // every off-topic prompt — re-armed when a prompt comes back aligned, cooled to avoid
        // flapping (MCP-GATE refinement). `considerDrift` raises the non-blocking island (Tier
        // 0) and returns whether it surfaced. SKIP a stale request (a crashed-relay leftover
        // reconciled on launch — the relay long since failed open). The reply carries the
        // EDGE-TRIGGERED verdict, so the Tier-1 hook coaches in-chat ONLY on a real veer.
        let stale = Date().timeIntervalSince1970 > req.expiresAt + 5
        let surfaced = (active && !stale) && vm.considerDrift(taskSummary: req.taskSummary, result: result, callId: req.callId)

        MCPFiles.write(MCPReply(callId: req.callId, verdict: surfaced ? .divergent : .aligned,
                                decidedAt: Date().timeIntervalSince1970),
                       to: MCPFiles.replyName(req.callId))
        MCPFiles.delete(file)   // remove the request; the relay/hook reads the reply
    }

    /// Reap req_/reply_ files older than the TTL — a crashed relay leaves at most one
    /// stale file, gone within a minute (the never-stuck idiom; the caller already failed open).
    private func reapOrphans() {
        let fm = FileManager.default
        let now = Date()
        for prefix in [MCPFiles.requestPrefix, MCPFiles.replyPrefix] {
            for name in MCPFiles.names(withPrefix: prefix) {
                let path = MCPFiles.url(name).path
                if let date = (try? fm.attributesOfItem(atPath: path)[.modificationDate]) as? Date,
                   now.timeIntervalSince(date) > MCPFiles.reapAfter {
                    MCPFiles.delete(name)
                }
            }
        }
    }
}
