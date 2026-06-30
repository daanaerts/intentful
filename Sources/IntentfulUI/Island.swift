import SwiftUI
import AppKit
import Combine
import IntentfulCore

/// The transient "an off-lane app was parked" payload the island grows to show.
/// Runtime-only — carries closures (allow / 5-min / always-slow-down) the watcher
/// wires with the app reference, so the view just renders + invokes.
public struct IslandBlock: Identifiable {
    public let id = UUID()
    public let target: Target
    public let intent: String        // for the escape-hero "← back to {intent}" + the quiet question
    public let lead: String          // "youtube" — the app/site name
    public let guide: String         // gray: "is this part of …?"  ·  wall: "you asked to keep this shut"
    public let isWall: Bool          // true = the wall (set aside / not this session): no open button
    public let breathSeconds: Int    // gray one-breath countdown (the breathing-disabled open); ignored when isWall
    public let offerSetAside: Bool   // gray only: offer the born-at-pull "set this aside" promote
    public let onOpen: () -> Void    // gray: open it anyway (enabled only after the breath)
    public let onSetAside: () -> Void
    public let onBack: () -> Void    // the escape-hero — dismiss the notice; the app stays parked
    public init(target: Target, intent: String, lead: String, guide: String,
                isWall: Bool, breathSeconds: Int = 0, offerSetAside: Bool = false,
                onOpen: @escaping () -> Void = {}, onSetAside: @escaping () -> Void = {},
                onBack: @escaping () -> Void = {}) {
        self.target = target; self.intent = intent; self.lead = lead; self.guide = guide
        self.isWall = isWall; self.breathSeconds = breathSeconds; self.offerSetAside = offerSetAside
        self.onOpen = onOpen; self.onSetAside = onSetAside; self.onBack = onBack
    }
}

/// The spawn-fork payload (MCP-GATE Phase 1) — a new thread wants to spawn while a
/// session is running. Runtime-only (carries closures), single-slot like `IslandBlock`.
/// "now" proceeds with zero penalty (parallelism untouched); "later" keeps the idea.
public struct IslandFork: Identifiable {
    public let id = UUID()
    public let taskSummary: String   // the thing that wants to spawn (Claude-sent / app name)
    public let intent: String        // the active focus, for "focusing on {intent}"
    public let keptCount: Int        // already kept this session — the trust-by-return demonstration
    public let confirmed: Bool       // post-"later" acknowledgment ("kept · it comes back"), then collapse
    public let reanchor: Bool        // SessionStart nudge (Phase 4.5): awareness only, no task/capture
    public let onNow: () -> Void     // proceed — zero penalty, the reactive default
    public let onLater: () -> Void   // keep it for later (→ engine.keep), stay put
    public init(taskSummary: String, intent: String, keptCount: Int, confirmed: Bool = false,
                reanchor: Bool = false,
                onNow: @escaping () -> Void = {}, onLater: @escaping () -> Void = {}) {
        self.taskSummary = taskSummary; self.intent = intent; self.keptCount = keptCount
        self.confirmed = confirmed; self.reanchor = reanchor
        self.onNow = onNow; self.onLater = onLater
    }
}

// (The judgement a fork is about is tracked on the VM via `forkCallId`, not on the payload,
//  so the now/later ground truth lands on the exact alignment-log entry — MCP-GATE M1.)

// The morphing "island" — one Dynamic-Island-style surface that replaces both the
// floating capsule and the block toast. It has three states that grow/shrink from a
// single black pill (ADR-0007 ambient register):
//   • collapsed — ring + intent (glanceable)
//   • more      — hover: progress + session actions (pause / i'm done)
//   • blocking  — an off-lane app was parked: warm guide + allow / 5 min
// Persistent across all three: the header (ring + intent). Always dark, like the
// real Island, so it ignores the system light/dark scheme.
//
// This is the pure view (explicit data → snapshot-friendly). The morphing NSPanel
// host + live wiring land in a follow-up; for now the controller can force a mode.
public struct IslandView: View {
    public enum Mode: Equatable { case collapsed, more, blocking, fork }

    let mode: Mode
    // header
    let intent: String
    let progress: Double          // 0…1 — ring + bar
    let minutesLeft: String       // "29m left" (expanded header)
    let time: String              // "25m" (compact — collapsed notch ear)
    let elapsedLabel: String      // "16 of 45 min" (reserved; bar carries it now)
    // block payload (ADR-0017)
    let appTarget: Target
    let lead: String              // "youtube" — the app/site name
    let guide: String             // gray: "is this part of …?"  ·  wall: "you asked to keep this shut"
    let isWall: Bool              // true = the wall (no open button); false = the gray one-breath
    let breathSeconds: Int        // gray countdown for the breathing-disabled "open anyway"
    let offerSetAside: Bool       // gray only: the born-at-pull "set this aside"
    /// When on a notched display: clamp the collapsed pill to the notch and give
    /// every state a square TOP / rounded BOTTOM (so it hangs from / merges with the
    /// notch). Off → a fully-rounded floating pill (external / non-notched Macs).
    let clamped: Bool
    let notchSize: CGSize
    /// A session is running (focusing / expired / break). When false the island is
    /// dormant — empty grey ring, "off" instead of a countdown, and a "start
    /// intentful session" prompt on hover — but it stays pinned to the notch.
    let active: Bool
    // fork payload (MCP-GATE Phase 1)
    let taskSummary: String       // the thing that wants to spawn (Claude-sent / app name)
    let keptCount: Int            // already kept this session — the trust-by-return demonstration
    let forkConfirmed: Bool       // post-"later" acknowledgment state
    let forkReanchor: Bool        // SessionStart re-anchor nudge (awareness only, no capture)
    // actions
    var onPause: () -> Void
    var onCancel: () -> Void
    var onDone: () -> Void
    var onOpen: () -> Void
    var onSetAside: () -> Void
    var onBack: () -> Void
    var onOpenApp: () -> Void   // tap anywhere that isn't a button → open intentful
    var onNow: () -> Void       // fork: proceed — zero penalty, parallelism untouched
    var onLater: () -> Void     // fork: keep it for later (→ engine.keep), stay put

    public init(mode: Mode, intent: String, progress: Double, minutesLeft: String,
                time: String = "",
                elapsedLabel: String = "",
                appTarget: Target = .app(bundleID: "", name: ""),
                lead: String = "", guide: String = "",
                isWall: Bool = false, breathSeconds: Int = 8, offerSetAside: Bool = false,
                clamped: Bool = false, notchSize: CGSize = .zero, active: Bool = true,
                taskSummary: String = "", keptCount: Int = 0, forkConfirmed: Bool = false,
                forkReanchor: Bool = false,
                onPause: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {},
                onDone: @escaping () -> Void = {},
                onOpen: @escaping () -> Void = {}, onSetAside: @escaping () -> Void = {},
                onBack: @escaping () -> Void = {}, onOpenApp: @escaping () -> Void = {},
                onNow: @escaping () -> Void = {}, onLater: @escaping () -> Void = {}) {
        self.mode = mode; self.intent = intent; self.progress = progress
        self.minutesLeft = minutesLeft; self.time = time; self.elapsedLabel = elapsedLabel
        self.appTarget = appTarget; self.lead = lead; self.guide = guide
        self.isWall = isWall; self.breathSeconds = breathSeconds; self.offerSetAside = offerSetAside
        self.clamped = clamped; self.notchSize = notchSize; self.active = active
        self.taskSummary = taskSummary; self.keptCount = keptCount; self.forkConfirmed = forkConfirmed
        self.forkReanchor = forkReanchor
        self.onPause = onPause; self.onCancel = onCancel; self.onDone = onDone
        self.onOpen = onOpen; self.onSetAside = onSetAside; self.onBack = onBack
        self.onOpenApp = onOpenApp
        self.onNow = onNow; self.onLater = onLater
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar                             // PERSISTS across states — never fades
            if mode != .collapsed {
                ext                            // ONLY this fades/slides in
                    .transition(.opacity)
            }
        }
        .frame(width: mode == .collapsed ? nil : contentWidth)
        .background(Theme.island, in: islandShape)
        .overlay(islandShape.stroke(.white.opacity(0.10)))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .fixedSize(horizontal: mode == .collapsed, vertical: true)
        // tap anywhere that isn't a button → open intentful (the session screen)
        .contentShape(islandShape)
        .onTapGesture { onOpenApp() }
    }

    static let expandedWidth: CGFloat = 360
    static let breathWidth: CGFloat = 372   // the gray one-breath grows wider — the intent is the anchor
    /// The gray one-breath blocking surface is deliberately the largest state: a reach you didn't
    /// plan is where the intent should fill the view. The wall + the rest keep the compact width.
    private var contentWidth: CGFloat { (mode == .blocking && !isWall) ? Self.breathWidth : Self.expandedWidth }
    static let notchEar: CGFloat = 52   // each side region beside the notch (symmetric → gap stays centred)
    private var radius: CGFloat { mode == .collapsed ? 23 : 26 }
    /// Notch-clamped: square top corners (flush to the screen edge), rounded bottom.
    /// Otherwise a fully-rounded pill.
    private var islandShape: AnyShape {
        if clamped {
            let r: CGFloat = mode == .collapsed ? 11 : 24
            return AnyShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: r,
                                                   bottomTrailingRadius: r, topTrailingRadius: 0,
                                                   style: .continuous))
        }
        return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    // MARK: the persistent bar — ring (left) + time (right), notch gap between
    private var topBar: some View {
        HStack(spacing: 0) {
            ringView(clamped ? 22 : 26).frame(width: clamped ? Self.notchEar : nil)
            if clamped {
                Spacer(minLength: notchSize.width)
                rightEar.frame(width: Self.notchEar)
            } else {
                Spacer(minLength: 10)
                rightEar
            }
        }
        .padding(.horizontal, clamped ? 0 : 13)
        .frame(height: clamped ? notchSize.height : 40)
    }

    // Right ear: the countdown when a session runs, a muted "off" when dormant.
    private var rightEar: some View {
        Text(active ? time : "off")
            .font(active ? Theme.mono(12.5, .semibold) : Theme.ui(12.5, .bold))
            .foregroundStyle(.white.opacity(active ? 1 : 0.4))
    }

    private func ringView(_ size: CGFloat) -> some View {
        let lw = size * 0.12
        return ZStack {
            Circle().stroke(.white.opacity(active ? 0.16 : 0.22), lineWidth: lw)
            if active {
                Circle().trim(from: 0, to: max(0.04, min(1, progress)))
                    .stroke(Theme.accentBright, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(1)   // shrink the ring 2px while keeping it centered in the same slot
        .frame(width: size, height: size)
    }

    // MARK: extended content (below the bar) — fades in
    @ViewBuilder private var ext: some View {
        if mode == .more { moreExt } else if mode == .fork { forkExt } else { blockExt }
    }

    // fork (MCP-GATE Phase 1): a new thread wants to spawn while you're focusing.
    // "now" is the zero-penalty default (ignoring auto-dismisses == now — brain_fry
    // design-impl 1: tax the reactive, never the intentional); "later" keeps the idea.
    @ViewBuilder private var forkExt: some View {
        if forkConfirmed { forkConfirmExt }
        else if forkReanchor { forkReanchorExt }
        else { forkChoiceExt }
    }

    // The SessionStart re-anchor nudge (Phase 4.5): no task yet at session-open, so this
    // is awareness only — name the focus, offer the calm way back. The escape is the hero
    // (the science: the re-anchor does the work); ignoring it auto-dismisses (= carry on).
    private var forkReanchorExt: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("focusing on").font(Theme.ui(11, .semibold)).foregroundStyle(.white.opacity(0.45))
                Text(intent).font(Theme.ui(11, .semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 8)
                if keptCount > 0 {
                    Text("\(keptCount) kept").font(Theme.ui(10.5, .semibold)).foregroundStyle(.white.opacity(0.4))
                }
            }
            Text("new thread.").font(Theme.ui(20, .bold)).foregroundStyle(.white)
            Button(action: onLater) {   // ← back to {intent} — the re-anchor (dismisses the nudge)
                Text(intent.isEmpty ? "← okay" : "← back to “\(intent)”")
                    .font(Theme.ui(12.5, .semibold)).foregroundStyle(Theme.onAccentBright)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 14).frame(height: 32).frame(maxWidth: .infinity)
                    .background(Theme.accentBright, in: Capsule())
            }
            .buttonStyle(.plain)
            Button(action: onNow) {     // carry on — this thread is on purpose
                Text("carry on").font(Theme.ui(12)).foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The choice: now (zero-penalty default) or later (keep it).
    private var forkChoiceExt: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("focusing on").font(Theme.ui(11, .semibold)).foregroundStyle(.white.opacity(0.45))
                Text(intent).font(Theme.ui(11, .semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 8)
                if keptCount > 0 {
                    Text("\(keptCount) kept").font(Theme.ui(10.5, .semibold)).foregroundStyle(.white.opacity(0.4))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("new thread.").font(Theme.ui(20, .bold)).foregroundStyle(.white)
                if !taskSummary.isEmpty {
                    Text(taskSummary).font(Theme.ui(13)).foregroundStyle(.white.opacity(0.6))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("now, or later?").font(Theme.ui(12.5)).foregroundStyle(.white.opacity(0.55))
            HStack(spacing: 9) {
                Button(action: onNow)   { Text("now →") }.buttonStyle(IslandChip(primary: true))
                Button(action: onLater) { Text("later") }.buttonStyle(IslandChip())
            }
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The "later" acknowledgment — names the reliable return (never relief / Zeigarnik),
    // so the brain learns it can let go of the chase (brain_fry §5). Auto-collapses.
    private var forkConfirmExt: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Theme.accentBright)
                Text("kept.").font(Theme.ui(16, .bold)).foregroundStyle(.white)
                Spacer(minLength: 8)
                if keptCount > 0 {
                    Text("\(keptCount) kept").font(Theme.ui(10.5, .semibold)).foregroundStyle(.white.opacity(0.4))
                }
            }
            Text("it comes back when you wrap up.").font(Theme.ui(12.5)).foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // hover: when a session runs, caption + intent + the three actions; when dormant,
    // a gentle prompt to begin.
    @ViewBuilder private var moreExt: some View {
        if active { activeMore } else { idleMore }
    }

    private var activeMore: some View {
        VStack(spacing: 13) {
            VStack(spacing: 1) {
                Text("focusing on").font(Theme.ui(11, .semibold)).foregroundStyle(.white.opacity(0.5))
                Text(intent).font(Theme.ui(15.5, .bold)).foregroundStyle(.white)
                    .lineLimit(2).truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Fixed slots (each ≈ its expanded width) so a button grows in place and
            // never reflows the centred row — applied OUTSIDE the button so its proven
            // hover-grow is untouched.
            HStack(spacing: 8) {
                // "step away" — never "pause" (ADR-0012, hard rule); matches the FocusView control.
                IconExpandButton(icon: .pause, label: "step away", action: onPause).frame(width: 104)
                IconExpandButton(icon: .cancel, label: "stop", action: onCancel).frame(width: 70)
                IconExpandButton(icon: .done, label: "done", primary: true, action: onDone).frame(width: 70)
            }
        }
        .padding(.top, 8).padding(.bottom, 15).padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
    }

    // dormant: no session — invite one (the locked CTA), opening intentful's gate.
    private var idleMore: some View {
        VStack(spacing: 10) {
            Text("no session running")
                .font(Theme.ui(12.5, .semibold)).foregroundStyle(.white.opacity(0.5))
            Button(action: onOpenApp) {
                Text("start intentful session")
                    .font(Theme.ui(13, .bold)).foregroundStyle(Theme.onAccentBright)
                    .padding(.horizontal, 16).frame(height: 32)
                    .background(Theme.accentBright, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 10).padding(.bottom, 15).padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    // blocking (ADR-0017): the wall (block list — no open) or the gray one-breath
    // (escape is the hero; "open anyway" breathes, disabled, for the countdown).
    @ViewBuilder private var blockExt: some View {
        if isWall { wallBlock } else { grayBreathBlock }
    }

    // The wall: compact. Nothing to open — only the calm way back.
    private var wallBlock: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                AppIcon(target: appTarget)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(lead).font(Theme.ui(13.5, .bold)).foregroundStyle(.white)
                    Text(guide).font(Theme.ui(12)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
                }
            }
            backHero
        }
        .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The gray one-breath, deliberately LARGE: the intent is the anchor (what you're actually
    // here for), the reflective question names the app and stays quiet (science: the escape +
    // delay do the work, not the message), the escape is the filled hero, and "open anyway"
    // breathes-disabled for the breath, then enables.
    private var grayBreathBlock: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 11) {
                AppIcon(target: appTarget)
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(lead).font(Theme.ui(15, .bold)).foregroundStyle(.white)
                    Text("off your path right now").font(Theme.ui(11.5)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
            }
            // the intent — the visual anchor
            VStack(alignment: .leading, spacing: 2) {
                Text("focusing on").font(Theme.ui(11, .semibold)).foregroundStyle(.white.opacity(0.45))
                Text(intent).font(Theme.ui(21, .bold)).foregroundStyle(.white)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            // the reflective question — quiet subtitle (names the app; "this" = the intent above)
            Text(guide).font(Theme.ui(12.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
            backHero
            BreathOpenButton(seconds: breathSeconds, action: onOpen)
            if offerSetAside {
                Button(action: onSetAside) {
                    Text("add to block list")
                        .font(Theme.ui(11, .medium)).foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain).frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The escape-hero — a prominent, filled "← back to what you're doing".
    private var backHero: some View {
        Button(action: onBack) {
            Text(intent.isEmpty ? "← okay" : "← back to “\(intent)”")
                .font(Theme.ui(12, .semibold)).foregroundStyle(Theme.onAccentBright)
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 14).frame(height: 30).frame(maxWidth: .infinity)
                .background(Theme.accentBright, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The gray-zone "open anyway" button: disabled and gently *breathing* for the full
/// pause (ADR-0017 ≈ 8s, one deep breath), then it enables. The breath IS the friction
/// (the *one sec* time-delay made visible); the escape beside it is the hero. Honors
/// reduce-motion (no pulse, just a static disabled→enabled). Self-contained countdown.
struct BreathOpenButton: View {
    let seconds: Int
    let action: () -> Void
    @State private var remaining: Int
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(seconds: Int, action: @escaping () -> Void) {
        self.seconds = seconds; self.action = action
        _remaining = State(initialValue: max(0, seconds))
    }

    private var ready: Bool { remaining <= 0 }

    var body: some View {
        Button(action: { if ready { action() } }) {
            Text(ready ? "open anyway" : "open anyway · \(remaining)s")
                .font(Theme.ui(12, .semibold))
                .foregroundStyle(.white.opacity(ready ? 0.9 : 0.4))
                .padding(.horizontal, 14).frame(height: 28).frame(maxWidth: .infinity)
                .background(.white.opacity(ready ? 0.14 : 0.06), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(ready ? 0.18 : 0.10)))
                .scaleEffect(breathing ? 1.025 : 0.985)
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .animation(reduceMotion ? nil : .easeInOut(duration: 2).repeatForever(autoreverses: true), value: breathing)
        .onAppear {
            if !reduceMotion { breathing = true }
            tick()
        }
    }

    // A 1s self-driving countdown. (No Date.now in the view — a plain repeating Timer.)
    private func tick() {
        guard remaining > 0 else { return }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            Task { @MainActor in
                if remaining > 0 { remaining -= 1 }
                if remaining <= 0 { t.invalidate() }
            }
        }
    }
}

/// A circular icon button that fluidly expands to a labelled pill on hover — our
/// tooltip replacement. The hover-grow is a single morphing `Button` (proven to work
/// in the non-activating panel via the `.activeAlways` `HoverProbe`); the FIXED slot
/// that stops it reflowing its neighbours is applied from OUTSIDE, at the call site
/// (`.frame(width:)`), so nothing here changes.
struct IconExpandButton: View {
    enum Glyph { case pause, cancel, done }
    let icon: Glyph
    let label: String
    var primary: Bool = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: hovered ? 6 : 0) {
                glyph.frame(width: 13, height: 13)
                if hovered {
                    Text(label).font(Theme.ui(12.5, .semibold)).fixedSize()
                        .transition(.opacity)
                }
            }
            .foregroundStyle(primary ? Theme.onAccentBright : .white)
            .padding(.horizontal, 10).frame(height: 32)
            .background(background, in: Capsule())
        }
        .buttonStyle(.plain)
        .background(HoverProbe { hovered = $0 })
        .animation(.spring(response: 0.34, dampingFraction: 0.74), value: hovered)
    }

    private var background: Color {
        if primary { return Theme.accentBright }   // brightened accent reads on black
        return .white.opacity(hovered ? 0.20 : 0.12)
    }

    @ViewBuilder private var glyph: some View {
        switch icon {
        case .pause:
            HStack(spacing: 2.4) {
                Capsule().frame(width: 2.6); Capsule().frame(width: 2.6)
            }.frame(height: 11)
        case .cancel:
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
        case .done:
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
        }
    }
}

/// `.activeAlways` hover probe (SwiftUI `.onHover` doesn't fire in our non-activating
/// panel; an AppKit tracking area does).
struct HoverProbe: NSViewRepresentable {
    var onChange: (Bool) -> Void
    func makeNSView(context: Context) -> NSView { V(onChange) }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class V: NSView {
        let cb: (Bool) -> Void
        init(_ cb: @escaping (Bool) -> Void) { self.cb = cb; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero,
                options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { cb(true) }
        override func mouseExited(with e: NSEvent) { cb(false) }
    }
}

// MARK: - Live host (binds the pure view to the session + hover + block payload)

/// Hover state, owned by the controller and updated from the container's tracking
/// area (the floating panel never activates, so SwiftUI `.onHover` can't be used).
final class IslandHoverState: ObservableObject { @Published var hovering = false }

/// Drives `IslandView` from the session: hover → `.more`, a parked app → `.blocking`,
/// otherwise `.collapsed`. Reports its size up so the container can size the hover
/// region. The morph is a SwiftUI spring **inside a fixed window** (no window
/// resize → corners stay round, nothing sweeps under the cursor).
struct IslandHost: View {
    @ObservedObject var vm: SessionViewModel
    @ObservedObject var hover: IslandHoverState
    var clamped: Bool
    var notchSize: CGSize
    var onOpenApp: () -> Void
    var onSize: (CGSize) -> Void

    private var mode: IslandView.Mode {
        if vm.islandBlock != nil { return .blocking }   // the wall/breath wins ties
        if vm.islandFork  != nil { return .fork }
        return hover.hovering ? .more : .collapsed
    }
    // The island is always pinned to the notch; this just switches its look between a
    // running session and the dormant "off" state.
    private var active: Bool { vm.phase != .idle }

    private var title: String {
        switch vm.phase {
        case .onBreak: return "🎟️ \(vm.breakRemainingLabel) left"
        case .expired: return "time's up 🌱"
        default:       return vm.intentSummary.isEmpty ? "what are you doing?" : vm.intentSummary
        }
    }
    // Time LEFT, not elapsed — the ring starts full and drains (a countdown the
    // eye reads at a glance). Untimed (free play) → full, since nothing's draining.
    private var progress: Double {
        guard let t = vm.totalMinutes, t > 0 else { return 1 }
        return max(0, 1 - vm.elapsed / (Double(t) * 60))
    }

    var body: some View {
        let b = vm.islandBlock
        let f = vm.islandFork
        IslandView(
            mode: mode, intent: title, progress: progress,
            minutesLeft: "\(vm.timeLabel) left", time: vm.timeLabel,
            appTarget: b?.target ?? .app(bundleID: "", name: ""),
            lead: b?.lead ?? "", guide: b?.guide ?? "",
            isWall: b?.isWall ?? false, breathSeconds: b?.breathSeconds ?? 8, offerSetAside: b?.offerSetAside ?? false,
            clamped: clamped, notchSize: notchSize, active: active,
            taskSummary: f?.taskSummary ?? "", keptCount: f?.keptCount ?? 0, forkConfirmed: f?.confirmed ?? false,
            forkReanchor: f?.reanchor ?? false,
            // Finishing from the notch: record it, then bring the main window forward so
            // the session-complete celebration (with its confetti) is actually seen —
            // otherwise the burst plays on a backgrounded window and is gone by the time
            // the user looks. (The main-window "i'm done" is already on-screen.)
            onPause: { vm.takeBreak() }, onCancel: { vm.cancel() },
            onDone: { vm.done(); MorphingIslandController.openApp() },
            onOpen: { b?.onOpen() }, onSetAside: { b?.onSetAside() }, onBack: { b?.onBack() },
            onOpenApp: onOpenApp,
            onNow: { f?.onNow() }, onLater: { f?.onLater() })
        .fixedSize()
        .animation(.spring(response: 0.40, dampingFraction: 0.82), value: mode)
        .animation(.easeInOut(duration: 0.25), value: active)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
        // pinned to the top-centre of the (fixed) window → grows straight down, so it
        // stays connected to the notch.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Hosts the live island in a FIXED, click-through floating panel pinned at the top
/// (the notch). The window never moves; the island morphs inside it (SwiftUI
/// spring). Clicks pass through everywhere except the pill (`hitTest`), and hover
/// comes from a stable tracking area + point-in-pill test (with collapse hysteresis)
/// — so nothing sweeps under the cursor and there's no flicker. Focus-immune.
@MainActor
public final class MorphingIslandController {
    // Tall enough for the largest state (the gray one-breath block) so the content never
    // overflows the fixed window — overflow would center it, pushing the top bar off the
    // screen edge and cropping the bottom. The window is click-through, so the extra
    // height costs nothing; the island stays top-pinned to the notch.
    private static let winSize = CGSize(width: 480, height: 480)
    private let panel: NSPanel
    private let container = IslandContainer()
    private let hover = IslandHoverState()
    private var cancellables = Set<AnyCancellable>()

    public init(vm: SessionViewModel) {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.winSize),
                        styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                        backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)  // sit at the notch / over the menu bar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false        // the pill draws its own shadow (window is mostly transparent)
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true

        let notch = NotchMetrics.current()
        container.frame = NSRect(origin: .zero, size: Self.winSize)
        container.onHover = { [weak self] inside in self?.hover.hovering = inside }
        let host = IslandHost(vm: vm, hover: hover, clamped: notch.hasNotch, notchSize: notch.size,
                              onOpenApp: { Self.openApp() }) {
            [weak self] size in self?.islandResized(size)
        }
        let hosting = NSHostingView(rootView: host)
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.install(hosting)
        panel.contentView = container

        vm.$phase.receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.update(phase) }
            .store(in: &cancellables)
        update(vm.phase)
    }

    private func update(_ phase: SessionPhase) {
        // The island is always pinned to the notch — even with no session, it shows the
        // dormant "off" look (and a start prompt on hover). The view switches its own
        // appearance on phase; the controller just keeps it on screen + positioned.
        position()
        panel.orderFrontRegardless()
    }

    private func position() {
        let notch = NotchMetrics.current()
        let s = Self.winSize
        // Notched: window top at the physical screen top (the notch line). Otherwise
        // just under the menu bar so the floating pill hangs there.
        let top = notch.hasNotch ? notch.screen.frame.maxY : notch.screen.visibleFrame.maxY
        let midX = notch.screen.frame.midX
        panel.setFrame(NSRect(x: (midX - s.width / 2).rounded(), y: top - s.height,
                              width: s.width, height: s.height), display: true)
    }

    /// Bring intentful forward — the session screen. We may be a hidden accessory after a
    /// ⌘Q (menu-bar/notch resident, ADR-0019), so restore the regular policy first. If the
    /// window is merely ordered-out it's still in `windows` → re-show it; if it was closed
    /// (destroyed), ask the SwiftUI layer to recreate it via `.intentfulReveal`.
    public static func openApp() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            NotificationCenter.default.post(name: .intentfulReveal, object: nil)
        }
    }

    /// The island's current size → the hover/active region, top-centred in the window.
    private func islandResized(_ size: CGSize) {
        let b = container.bounds
        container.islandRect = NSRect(x: ((b.width - size.width) / 2).rounded(),
                                      y: b.height - size.height, width: size.width, height: size.height)
    }
}

/// Notch geometry for the active built-in display (read at runtime — sizes differ
/// per model, so never hardcode). `hasNotch == false` on external / non-notched Macs.
struct NotchMetrics {
    let screen: NSScreen
    let hasNotch: Bool
    let size: CGSize        // notch width × height (zero when no notch)

    static func current() -> NotchMetrics {
        let notched = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        let screen = notched ?? NSScreen.main ?? NSScreen.screens.first!
        let top = screen.safeAreaInsets.top
        if top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            let width = max(140, r.minX - l.maxX)   // gap between the side areas = notch width
            return NotchMetrics(screen: screen, hasNotch: true, size: CGSize(width: width, height: top))
        }
        return NotchMetrics(screen: screen, hasNotch: false, size: .zero)
    }
}

/// Fixed content view: click-through except over the pill, and a stable tracking
/// area that drives hover by testing the cursor against the island rect (with a
/// short collapse delay so edge-jitter doesn't flicker).
final class IslandContainer: NSView {
    var islandRect: NSRect = .zero
    var onHover: ((Bool) -> Void)?
    private var hosting: NSView?
    private var inside = false
    private var collapse: DispatchWorkItem?

    func install(_ view: NSView) { hosting = view; addSubview(view) }

    // Pass clicks through the transparent areas; keep them on the pill + its buttons.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self))
    }
    override func mouseMoved(with e: NSEvent)   { evaluate(e) }
    override func mouseEntered(with e: NSEvent) { evaluate(e) }
    override func mouseExited(with e: NSEvent)  { NSCursor.arrow.set(); set(false) }

    private func evaluate(_ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let over = islandRect.insetBy(dx: -6, dy: -6).contains(p)
        // The whole island is clickable (tap → open intentful), so show the hand over
        // it, reasserting on every move (a one-shot set() gets clobbered as the cursor
        // is repeatedly reset). TODO: this only takes effect while intentful is the
        // foreground app — macOS gives the *frontmost* app ownership of the cursor, and
        // our panel is intentionally non-activating, so a background hover can't override
        // the pointer without stealing focus. Accepted limitation for now.
        (over ? NSCursor.pointingHand : NSCursor.arrow).set()
        set(over)
    }
    private func set(_ value: Bool) {
        collapse?.cancel()
        if value {
            if !inside { inside = true; onHover?(true) }
        } else if inside {
            let work = DispatchWorkItem { [weak self] in self?.inside = false; self?.onHover?(false) }
            collapse = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }
    }
}

/// Island action chip — white-on-dark (the island is always dark), with a coral
/// `primary` variant for the one affirmative action.
struct IslandChip: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(12.5, .semibold))
            .foregroundStyle(primary ? Theme.onAccentBright : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(primary ? AnyShapeStyle(Theme.accentBright)
                                : AnyShapeStyle(.white.opacity(configuration.isPressed ? 0.22 : 0.13)),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .handCursor()
    }
}
