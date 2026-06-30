import SwiftUI
import AppKit
import IntentfulCore

/// Live countdown state for a shown interstitial.
@MainActor
final class FrictionState: ObservableObject {
    @Published var secondsRemaining: Int
    let total: Int
    let targetName: String
    let intent: String
    let kryptonite: Bool
    let held: Bool
    var offerAlwaysBlock = false
    var onAddToSession: () -> Void = {}
    var onTicket: () -> Void = {}
    var onAlwaysBlock: () -> Void = {}
    var onBack: () -> Void = {}

    init(total: Int, targetName: String, intent: String, kryptonite: Bool, held: Bool) {
        self.secondsRemaining = total
        self.total = total
        self.targetName = targetName
        self.intent = intent
        self.kryptonite = kryptonite
        self.held = held
    }
}

struct FrictionPanelView: View {
    @ObservedObject var state: FrictionState
    var body: some View {
        ZStack {
            Color.black.opacity(Theme.Dim.scrim).ignoresSafeArea()   // the screen recedes — the block
            // The card is a self-contained native material alert (ADR-0007) — it
            // brings its own surface/shadow, so we just center it on the scrim.
            FrictionInterstitialView(
                intensity: state.kryptonite ? .kryptonite : .standard,
                held: state.held,
                targetName: state.targetName,
                intent: state.intent,
                secondsRemaining: state.secondsRemaining,
                totalSeconds: state.total,
                offerAlwaysBlock: state.offerAlwaysBlock,
                onAddToSession: state.onAddToSession,
                onTicket: state.onTicket,
                onAlwaysBlock: state.onAlwaysBlock,
                onBack: state.onBack
            )
        }
    }
}

/// Shows the friction interstitial in a dismissable floating panel (never a
/// shield) and runs the countdown. NOT full-screen, NOT above the menu bar —
/// so the panic toggle stays reachable.
@MainActor
public final class FrictionPanelController {
    private var panel: NSPanel?
    private var timer: Timer?
    public init() {}
    public var isShowing: Bool { panel != nil }

    /// The warm timed pause: dims the screen, counts down, and auto-releases
    /// (`onWaitedOut`) when it reaches zero. The off-lane app is already hidden.
    public func presentPause(targetName: String, intent: String, seconds: Int, strong: Bool,
                             onAddToSession: @escaping () -> Void, onTicket: @escaping () -> Void,
                             onWaitedOut: @escaping () -> Void, onAlwaysBlock: (() -> Void)? = nil) {
        let total = max(1, seconds)
        let state = FrictionState(total: total, targetName: targetName, intent: intent, kryptonite: strong, held: false)
        state.onAddToSession = { [weak self] in onAddToSession(); self?.dismiss() }
        state.onTicket = { [weak self] in onTicket(); self?.dismiss() }
        state.onBack = { [weak self] in self?.dismiss() }
        if let onAlwaysBlock {
            state.offerAlwaysBlock = true
            state.onAlwaysBlock = { [weak self] in onAlwaysBlock(); self?.dismiss() }
        }
        showPanel(state)

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak state] _ in
            Task { @MainActor in
                guard let self, let state, self.isShowing else { return }
                if state.secondsRemaining <= 1 { onWaitedOut(); self.dismiss() }   // opens on its own = a detour
                else { state.secondsRemaining -= 1 }
            }
        }
    }

    /// The "not this session" hold: same dimmed card, no countdown, no
    /// auto-release. Escapes are the 🎟️ ticket, ← back (stays held), and panic.
    public func presentHold(targetName: String, intent: String,
                            onTicket: @escaping () -> Void, onBack: @escaping () -> Void = {},
                            onAlwaysBlock: (() -> Void)? = nil) {
        let state = FrictionState(total: 0, targetName: targetName, intent: intent, kryptonite: true, held: true)
        state.onTicket = { [weak self] in onTicket(); self?.dismiss() }
        state.onBack = { [weak self] in onBack(); self?.dismiss() }
        if let onAlwaysBlock {
            state.offerAlwaysBlock = true
            state.onAlwaysBlock = { [weak self] in onAlwaysBlock(); self?.dismiss() }
        }
        showPanel(state)
    }

    /// Full-screen (below the menu bar, so the toggle stays reachable) — the
    /// screen dims and the card takes over. Still a dismissable panel, never a
    /// true shield: back button + panic key always work.
    private func showPanel(_ state: FrictionState) {
        dismiss()
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let p = NSPanel(contentRect: frame,
                        styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.contentView = NSHostingView(rootView: FrictionPanelView(state: state))
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        panel = p
    }

    public func dismiss() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
    }
}

/// Watches which app comes to the foreground; when it's an off-lane app that
/// enforcement covers (armed + focusing), it quietly PARKS the app — hides it so it
/// never really opens, focus snaps back to your work on its own — and announces it
/// with a native notification (`BlockAnnouncer`), never a screen-stealing overlay.
/// Reversible (`hide()`, never kill). Bounded by the dev guard's armed set.
@MainActor
public final class AppActivationWatcher {
    private let vm: SessionViewModel
    private let friction = FrictionPanelController()   // preserved for the overlay variants — currently bypassed
    private var observers: [NSObjectProtocol] = []
    private var blockTimer: Timer?

    public init(vm: SessionViewModel) {
        self.vm = vm
        // Re-park on EVERY way an off-lane app can come forward — not just the first
        // activation. Cmd-Tab back to a *hidden* app fires didUnhide (and/or
        // didActivate); a fresh open fires didLaunch. Watching only didActivate let
        // the second visit slip through (the "blocks only once" bug).
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.handle(note) }
            })
        }
    }

    private func handle(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier else { return }
        let name = app.localizedName ?? bundleID
        vm.bumpUsage(bundleID)
        let target = Target.app(bundleID: bundleID, name: name)
        // frictionCheck gates (enforcement on + focusing + armed) and shadow-logs the rest.
        guard let friction = vm.frictionCheck(target) else { return }

        // The off-lane app is quietly PARKED — hidden so it never really opens, focus
        // snaps back on its own — and the morphing island (ADR-0007) grows to show a
        // warm guide + options. hide() is reversible (never kill) → zero data-loss.
        app.hide()

        // Warm copy: kryptonite/rabbit-hole targets get the "rabbit hole" guide;
        // everything else gets the "it'll keep" reassurance with your progress.
        let strong: Bool = { if case .pause(_, let s) = friction { return s }; return true }()  // .hold ⇒ strong
        let mins = Int(vm.elapsed / 60)
        let lead = "\(name.lowercased()) can wait"
        let guide = strong ? "this one's a rabbit hole for you"
                  : mins > 0 ? "it'll keep till you're done — you're \(mins) min in"
                  : "it'll keep till you're done"
        let alreadyRabbit = vm.blocklist.contains { TargetMatcher.matches($0, target) }

        vm.islandBlock = IslandBlock(
            target: target, lead: lead, guide: guide, offerAlwaysBlock: !alreadyRabbit,
            onAllow:      { [weak self] in self?.vm.allow(target); self?.bringToFront(app); self?.clearBlock() },
            onIndulge:    { [weak self] in self?.vm.indulge(target); self?.bringToFront(app); self?.clearBlock() },
            // born at the pull: promote to a standing rabbit-hole (strong pause every
            // session). Leave it parked — that's the point.
            onAlwaysBlock: { [weak self] in self?.vm.alwaysBlock(target); self?.clearBlock() })

        // Transient: auto-dismiss the notice after a few seconds (the park still holds).
        blockTimer?.invalidate()
        blockTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.clearBlock() }
        }
    }

    private func clearBlock() {
        blockTimer?.invalidate(); blockTimer = nil
        vm.islandBlock = nil
    }

    /// Follow through the user's original "open it" intent — but now WE open it:
    /// unhide + bring fully to the front. `openApplication(activates:)` is reliable
    /// even when called from our non-activating toast (bare `activate()` isn't).
    private func bringToFront(_ app: NSRunningApplication) {
        app.unhide()
        if let url = app.bundleURL {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
        } else {
            app.activate()
        }
    }

    /// The panic hotkey: drop any notice and switch enforcement off for the session.
    public func panic() {
        clearBlock()
        friction.dismiss()
        vm.disableEnforcement()
    }

    deinit {
        let nc = NSWorkspace.shared.notificationCenter
        observers.forEach { nc.removeObserver($0) }
    }
}
