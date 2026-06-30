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
    public let lead: String
    public let guide: String
    public let offerAlwaysBlock: Bool
    public let onAllow: () -> Void
    public let onIndulge: () -> Void
    public let onAlwaysBlock: () -> Void
    public init(target: Target, lead: String, guide: String, offerAlwaysBlock: Bool,
                onAllow: @escaping () -> Void, onIndulge: @escaping () -> Void,
                onAlwaysBlock: @escaping () -> Void) {
        self.target = target; self.lead = lead; self.guide = guide
        self.offerAlwaysBlock = offerAlwaysBlock
        self.onAllow = onAllow; self.onIndulge = onIndulge; self.onAlwaysBlock = onAlwaysBlock
    }
}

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
    public enum Mode: Equatable { case collapsed, more, blocking }

    let mode: Mode
    // header
    let intent: String
    let progress: Double          // 0…1 — ring + bar
    let minutesLeft: String       // "29m left" (expanded header)
    let time: String              // "25m" (compact — collapsed notch ear)
    let elapsedLabel: String      // "16 of 45 min" (reserved; bar carries it now)
    // block payload
    let appTarget: Target
    let lead: String              // "steam can wait"
    let guide: String             // "it'll keep till you're done — you're 16 min in"
    let offerAlwaysBlock: Bool
    /// When on a notched display: clamp the collapsed pill to the notch and give
    /// every state a square TOP / rounded BOTTOM (so it hangs from / merges with the
    /// notch). Off → a fully-rounded floating pill (external / non-notched Macs).
    let clamped: Bool
    let notchSize: CGSize
    /// A session is running (focusing / expired / break). When false the island is
    /// dormant — empty grey ring, "off" instead of a countdown, and a "start
    /// intentful session" prompt on hover — but it stays pinned to the notch.
    let active: Bool
    // actions
    var onPause: () -> Void
    var onCancel: () -> Void
    var onDone: () -> Void
    var onAllow: () -> Void
    var onIndulge: () -> Void
    var onAlwaysBlock: () -> Void
    var onOpenApp: () -> Void   // tap anywhere that isn't a button → open intentful

    public init(mode: Mode, intent: String, progress: Double, minutesLeft: String,
                time: String = "",
                elapsedLabel: String = "",
                appTarget: Target = .app(bundleID: "", name: ""),
                lead: String = "", guide: String = "", offerAlwaysBlock: Bool = true,
                clamped: Bool = false, notchSize: CGSize = .zero, active: Bool = true,
                onPause: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {},
                onDone: @escaping () -> Void = {},
                onAllow: @escaping () -> Void = {}, onIndulge: @escaping () -> Void = {},
                onAlwaysBlock: @escaping () -> Void = {}, onOpenApp: @escaping () -> Void = {}) {
        self.mode = mode; self.intent = intent; self.progress = progress
        self.minutesLeft = minutesLeft; self.time = time; self.elapsedLabel = elapsedLabel
        self.appTarget = appTarget; self.lead = lead; self.guide = guide
        self.offerAlwaysBlock = offerAlwaysBlock
        self.clamped = clamped; self.notchSize = notchSize; self.active = active
        self.onPause = onPause; self.onCancel = onCancel; self.onDone = onDone
        self.onAllow = onAllow; self.onIndulge = onIndulge; self.onAlwaysBlock = onAlwaysBlock
        self.onOpenApp = onOpenApp
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar                             // PERSISTS across states — never fades
            if mode != .collapsed {
                ext                            // ONLY this fades/slides in
                    .transition(.opacity)
            }
        }
        .frame(width: mode == .collapsed ? nil : Self.expandedWidth)
        .background(Theme.island, in: islandShape)
        .overlay(islandShape.stroke(.white.opacity(0.10)))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .fixedSize(horizontal: mode == .collapsed, vertical: true)
        // tap anywhere that isn't a button → open intentful (the session screen)
        .contentShape(islandShape)
        .onTapGesture { onOpenApp() }
    }

    static let expandedWidth: CGFloat = 332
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
        .frame(width: size, height: size)
    }

    // MARK: extended content (below the bar) — fades in
    @ViewBuilder private var ext: some View {
        if mode == .more { moreExt } else { blockExt }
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
                    .lineLimit(1).truncationMode(.tail)
            }
            // Fixed slots (each ≈ its expanded width) so a button grows in place and
            // never reflows the centred row — applied OUTSIDE the button so its proven
            // hover-grow is untouched.
            HStack(spacing: 8) {
                IconExpandButton(icon: .pause, label: "pause", action: onPause).frame(width: 70)
                IconExpandButton(icon: .cancel, label: "cancel", action: onCancel).frame(width: 78)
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

    // blocking: warm guide + contain-the-lapse options
    private var blockExt: some View {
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
            HStack(spacing: 8) {
                Button("allow this session", action: onAllow).buttonStyle(IslandChip())
                Button("just 5 min", action: onIndulge).buttonStyle(IslandChip())
            }
            if offerAlwaysBlock {
                Button(action: onAlwaysBlock) {
                    Label("always slow this down", systemImage: "tortoise")
                        .font(Theme.ui(11, .medium)).foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        if vm.islandBlock != nil { return .blocking }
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
        IslandView(
            mode: mode, intent: title, progress: progress,
            minutesLeft: "\(vm.timeLabel) left", time: vm.timeLabel,
            appTarget: b?.target ?? .app(bundleID: "", name: ""),
            lead: b?.lead ?? "", guide: b?.guide ?? "", offerAlwaysBlock: b?.offerAlwaysBlock ?? true,
            clamped: clamped, notchSize: notchSize, active: active,
            onPause: { vm.takeBreak() }, onCancel: { vm.cancel() }, onDone: { vm.done() },
            onAllow: { b?.onAllow() }, onIndulge: { b?.onIndulge() }, onAlwaysBlock: { b?.onAlwaysBlock() },
            onOpenApp: onOpenApp)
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
    private static let winSize = CGSize(width: 480, height: 300)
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

    /// Bring intentful forward — the session screen (the intent for this session).
    static func openApp() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
            w.makeKeyAndOrderFront(nil)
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
