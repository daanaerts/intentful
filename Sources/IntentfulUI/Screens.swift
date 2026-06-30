import SwiftUI
import AppKit
import IntentfulCore

// The Home screen (the command field) lives in `Home.swift`. This file holds the
// in-session + navigation screens: Focus, Done, Break, the menu-bar panel, and the
// live `RootView` router.

// MARK: - Focus (+ taper when expired)

public struct FocusView: View {
    let intent: String
    let elapsedMin: Int
    let totalMin: Int?
    let expired: Bool
    let openFreely: [Target]
    let safelist: [Target]
    let candidateApps: [Target]
    let candidateSites: [Target]
    var onDone: () -> Void
    var onBreak: () -> Void
    var onExtend: () -> Void
    var onCancel: () -> Void
    var onAllow: (Target, Bool) -> Void
    var onDisallow: (Target) -> Void
    var onOpen: (Target) -> Void
    var onSettings: () -> Void

    @State private var showAdd = false
    @State private var confirmStop = false
    @State private var confirmDone = false
    @State private var gearHover = false

    public init(intent: String, elapsedMin: Int, totalMin: Int?, expired: Bool,
                openFreely: [Target] = [], safelist: [Target] = [],
                candidateApps: [Target] = [], candidateSites: [Target] = [],
                onDone: @escaping () -> Void, onBreak: @escaping () -> Void, onExtend: @escaping () -> Void,
                onCancel: @escaping () -> Void = {},
                onAllow: @escaping (Target, Bool) -> Void = { _, _ in },
                onDisallow: @escaping (Target) -> Void = { _ in },
                onOpen: @escaping (Target) -> Void = { _ in },
                onSettings: @escaping () -> Void = {}) {
        self.intent = intent; self.elapsedMin = elapsedMin; self.totalMin = totalMin; self.expired = expired
        self.openFreely = openFreely; self.safelist = safelist
        self.candidateApps = candidateApps; self.candidateSites = candidateSites
        self.onDone = onDone; self.onBreak = onBreak; self.onExtend = onExtend; self.onCancel = onCancel
        self.onAllow = onAllow; self.onDisallow = onDisallow; self.onOpen = onOpen
        self.onSettings = onSettings
    }

    public var body: some View {
        // "i'm done" routes through a full-screen check first — did the session land?
        // (yes → record it · no → drop it · back → keep going). Not an ugly dialog.
        if confirmDone {
            DoneConfirmView(intent: intent,
                            onSucceeded: onDone,
                            onCanceled: onCancel,
                            onBack: { confirmDone = false })
        } else {
            focusBody
        }
    }

    private var focusBody: some View {
        // Mockup order (theme-a-screens.html · 03 focusing): the ring leads, then the
        // "focusing on" label + intent, then the tray, then the actions.
        VStack(spacing: 20) {
            ProgressRing(fraction: fraction, label: ringLabel, sublabel: ringSublabel)
                .frame(width: 130, height: 130)

            VStack(spacing: 6) {
                Text(expired ? "time's up 🌱" : "focusing on")
                    .font(Theme.rounded(15, .semibold)).foregroundStyle(Theme.muted)
                Text(intent)
                    .font(Theme.rounded(28, .bold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
            }

            sessionTray
                .padding(.top, 14)

            HStack(spacing: 10) {
                CTAButton("✓ i'm done") { confirmDone = true }
                // more time — bump the deadline (taper kicks in once expired). Only for a
                // timeboxed session; an open-ended one has no countdown to extend.
                if totalMin != nil {
                    IconActionButton("goforward.plus", help: "more time", action: onExtend)
                }
                if !expired {
                    // mid-session → step away (holds the timer, stays in-session).
                    IconActionButton("pause.fill", help: "step away — holds the timer", action: onBreak)
                }
                stopButton
            }
            .padding(.top, 14)
        }
        .screen()
        // A quiet gear, top-trailing — same affordance as Home (ADR-0019: settings
        // reachable from every surface, not just the command field). Overlay so the
        // centered focus layout is untouched.
        .overlay(alignment: .topTrailing) { settingsGear }
    }

    private var settingsGear: some View {
        Button(action: onSettings) {
            Image(systemName: "gearshape")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(gearHover ? Theme.ink : Theme.muted)
                .padding(6)
        }
        .buttonStyle(.plain).handCursor().help("settings · ⌘,")
        .onHover { gearHover = $0 }
        .padding(Theme.Space.lg)
    }

    // The session's open apps + sites as large, tappable tiles, with a trailing
    // (+) to add one mid-session — reuses the same picker as shaping/settings.
    private var sessionTray: some View {
        FlowLayout(spacing: 14, rowSpacing: 16) {
            ForEach(allowedApps + allowedSites, id: \.self) { target in
                SessionTile(target: target, onOpen: { onOpen(target) })
            }
            AddSessionTile { showAdd = true }
                .popover(isPresented: $showAdd, arrowEdge: .bottom) {
                    AddTargetPopover(apps: candidateApps, sites: candidateSites) { target, remember in
                        onAllow(target, remember); showAdd = false
                    }
                }
        }
        .frame(maxWidth: 640)
    }

    // Stop early — discards without recording (vm.cancel). A quiet icon, behind a
    // confirm so it's never a one-tap accident.
    private var stopButton: some View {
        IconActionButton("xmark", help: "stop session") { confirmStop = true }
        .confirmationDialog("stop this session?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("stop session", role: .destructive, action: onCancel)
            Button("keep going", role: .cancel) {}
        } message: {
            Text("this one won't be saved.")
        }
    }

    // The always-allowed apps/sites (1Password, Messages, …) join every session, so
    // they'd clutter the tray without telling the user anything about *this* session.
    // Show only what shapes this lane — drop anything on the safelist (ADR-0017 white).
    private var allowedApps: [Target] {
        openFreely.filter { $0.type == .app && !TargetMatcher.matches($0, anyOf: safelist) }
    }
    private var allowedSites: [Target] {
        openFreely.filter { $0.type == .site && !TargetMatcher.matches($0, anyOf: safelist) }
    }

    // Time LEFT — the ring starts full and drains as the session burns down, and the
    // figure counts the remaining minutes down (never the minutes already spent).
    private var fraction: Double {
        guard let t = totalMin, t > 0 else { return 1 }
        return max(0, 1 - Double(elapsedMin) / Double(t))
    }
    private var ringLabel: String {
        guard let t = totalMin else { return "\(elapsedMin)m" }
        return "\(max(0, t - elapsedMin))m"
    }
    private var ringSublabel: String? { totalMin != nil ? "left" : nil }
}

// MARK: - Done check (the "did it land?" gate before the payoff)

/// A calm full-screen confirm between "i'm done" and the celebration — no ugly
/// dialog. Yes records the session; no drops it (no shame); back returns to focus.
public struct DoneConfirmView: View {
    let intent: String
    var onSucceeded: () -> Void
    var onCanceled: () -> Void
    var onBack: () -> Void

    public init(intent: String, onSucceeded: @escaping () -> Void,
                onCanceled: @escaping () -> Void, onBack: @escaping () -> Void) {
        self.intent = intent; self.onSucceeded = onSucceeded
        self.onCanceled = onCanceled; self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 18) {
            Orb(size: 56)
            Text("focusing on")
                .font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
            Text(intent)
                .font(Theme.rounded(23, .semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text("did you get there?")
                .font(Theme.rounded(28, .bold)).foregroundStyle(Theme.ink)
                .padding(.top, 4)

            VStack(spacing: 10) {
                CTAButton("yes, it's done", action: onSucceeded)
                Button("no, not this time", action: onCanceled).buttonStyle(GhostButtonStyle())
            }
            .frame(maxWidth: 300)
            .padding(.top, 8)

            Button(action: onBack) {
                Text("← back").font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).handCursor()
            .padding(.top, 2)
        }
        .screen()
    }
}

/// A session app/site on the Focus screen, iOS-home-screen style (same look as the
/// shaping grid): tap the icon to open it now. Apps carry their real macOS icon;
/// sites show the globe well (ADR-0005).
struct SessionTile: View {
    let target: Target
    var onOpen: () -> Void
    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 6) {
                icon
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile))
                    .shadow(color: Theme.ink.opacity(0.15), radius: 3, y: 2)
                Text(target.name)
                    .font(Theme.rounded(10, .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).frame(maxWidth: 70)
            }
        }
        .buttonStyle(.plain).handCursor()
        .help("open \(target.name)")
    }

    @ViewBuilder private var icon: some View {
        if target.type == .app {
            AppIcon(target: target)
        } else {
            ZStack {
                Theme.tile
                Image(systemName: "globe")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(Theme.ink2)
            }
        }
    }
}

/// The trailing (+) tile — opens the app/site picker to add a target mid-session.
struct AddSessionTile: View {
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: Theme.Radius.tile)
                    .strokeBorder(Theme.line2, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    .frame(width: 58, height: 58)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(Theme.muted)
                    )
                Text("add")
                    .font(Theme.rounded(10, .medium))
                    .foregroundStyle(Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).handCursor()
        .help("add an app or site to this session")
    }
}

/// A wrapping, center-aligned flow — so a lone tile sits centered under the ring
/// and many tiles wrap into centered rows (the focus tray).
struct FlowLayout: Layout {
    var spacing: CGFloat = 14
    var rowSpacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = rows(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + rowSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var y = bounds.minY
        for row in rows(maxWidth: bounds.width, subviews: subviews) {
            var x = bounds.minX + (bounds.width - row.width) / 2   // center each row
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let projected = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty && projected > maxWidth {
                rows.append(row)
                row = Row(indices: [i], width: size.width, height: size.height)
            } else {
                row.indices.append(i)
                row.width = projected
                row.height = max(row.height, size.height)
            }
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

struct AddTargetPopover: View {
    let apps: [Target]
    let sites: [Target]
    var onAdd: (Target, Bool) -> Void
    @State private var mode = 0
    @State private var query = ""
    @State private var remember = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $mode) {
                Text("an app").tag(0)
                Text("a website").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if mode == 0 {
                TextField("search apps", text: $query).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredApps, id: \.self) { app in
                            Button { onAdd(app, remember) } label: {
                                HStack(spacing: 7) {
                                    AppIcon(target: app).frame(width: 18, height: 18)
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                    Text(app.name)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain).handCursor()
                            .padding(.vertical, 3).padding(.horizontal, 4)
                        }
                    }
                }
                .frame(height: 170)
            } else {
                TextField("example.com", text: $query).textFieldStyle(.roundedBorder)
                Button("add website") {
                    let trimmed = query.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    onAdd(Target.site(host: trimmed), remember)
                }
                .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Toggle("remember next time too", isOn: $remember)
                .font(.system(size: 11)).toggleStyle(.checkbox)
        }
        .padding(14)
        .frame(width: 290)
    }

    private var filteredApps: [Target] {
        query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
}

// MARK: - Done (the dopamine payoff)

public struct DoneView: View {
    let minutes: Int
    let intent: String
    let detours: Int
    let reclaimedHours: Int
    let keptCount: Int
    var onReviewKept: () -> Void
    var onContinue: () -> Void

    public init(minutes: Int, intent: String, detours: Int, reclaimedHours: Int,
                keptCount: Int = 0, onReviewKept: @escaping () -> Void = {},
                onContinue: @escaping () -> Void) {
        self.minutes = minutes; self.intent = intent; self.detours = detours
        self.reclaimedHours = reclaimedHours; self.keptCount = keptCount
        self.onReviewKept = onReviewKept; self.onContinue = onContinue
    }

    public var body: some View {
        ZStack {
            doneBody
            ConfettiView().allowsHitTesting(false).ignoresSafeArea()
        }
    }

    private var doneBody: some View {
        VStack(spacing: 14) {
            Orb(size: 56)
            Text("session complete").font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
            Text(intent)
                .font(Theme.rounded(23, .semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)

            // The figure carries the moment — set big in accent mono (ADR-0013).
            Text("\(minutes)").font(Theme.mono(60, .semibold)).foregroundStyle(Theme.accent)
            Text("focused minutes reclaimed").font(Theme.rounded(15, .medium)).foregroundStyle(Theme.ink2)
            Text(subline)
                .font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.top, 2)

            // Session-end resurface seam (MCP-GATE Phase 2) — show, don't tell: the
            // count IS the message; "look at them" is the agency, never "we saved these".
            if keptCount > 0 {
                Button(action: onReviewKept) {
                    HStack(spacing: 6) {
                        Text("\(keptCount) \(keptCount == 1 ? "idea" : "ideas") you kept")
                            .font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.ink2)
                        Text("look at them →").font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .buttonStyle(.plain).handCursor().padding(.top, 8)
            }

            HStack(spacing: 10) {
                Button("done", action: onContinue).buttonStyle(GhostButtonStyle())
                CTAButton("start another", action: onContinue)
            }
            .frame(maxWidth: 380)
            .padding(.top, 16)
        }
        .screen()
    }

    private var detoursText: String { detours == 0 ? "zero detours" : "\(detours) detours" }
    /// Consistency, not streaks — frame the return, never a perfect record.
    private var subline: String {
        "\(detoursText) · \(reclaimedHours)h reclaimed this week"
    }
}

/// A pure-SwiftUI confetti fountain for the done screen — a calm spray rises from
/// centre, then floats down on low gravity, each piece swaying and tumbling smoothly
/// (no jitter). Low-variance by design: few pieces, narrow launch, gentle motion. No
/// third-party deps (ADR-0001); colours come from the Theme palette.
public struct ConfettiView: View {
    private struct Piece {
        let vx: CGFloat            // launch velocity, points / sec (screen coords, +y down)
        let vy: CGFloat           // negative = upward
        let gravity: CGFloat      // points / sec² — kept low for a slow float
        let originX: CGFloat      // launch point, fraction of width (narrow band near centre)
        let size: CGFloat
        let spin: Double          // radians / sec — slow tumble
        let swayAmp: CGFloat      // horizontal drift amplitude, points
        let swayFreq: Double      // drift frequency
        let phase: Double         // per-piece phase so sway + tumble don't sync
        let delay: Double         // gentle emission stagger
        let color: Color
    }

    /// When set, the burst is drawn at this fixed age — for static snapshots that can't
    /// run the timeline. nil in the real app, where the animation drives `now`.
    var debugAge: Double? = nil

    @State private var pieces: [Piece] = []
    @State private var start = Date()
    private let life = 4.2         // seconds a piece stays alive (slow, gentle fall)
    private let originY: CGFloat = 0.36

    public init(debugAge: Double? = nil) { self.debugAge = debugAge }

    public var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let now = debugAge ?? tl.date.timeIntervalSince(start)
                let pieces = self.pieces.isEmpty ? Self.makePieces() : self.pieces
                for p in pieces {
                    let age = now - p.delay
                    guard age >= 0, age <= life else { continue }
                    let a = CGFloat(age)
                    // Smooth leaf-like sway (continuous sine) layered on a low-gravity arc.
                    let x = p.originX * size.width + p.vx * a
                        + p.swayAmp * CGFloat(sin(p.swayFreq * age + p.phase))
                    let y = originY * size.height + p.vy * a + 0.5 * p.gravity * a * a
                    guard y < size.height + 60 else { continue }

                    // Ease in over the first 0.3s, ease out over the last 1.1s — no pop.
                    let rise = min(1, age / 0.3)
                    let fall = age > life - 1.1 ? max(0, (life - age) / 1.1) : 1
                    let alpha = CGFloat(rise * fall)
                    let rot = p.spin * age
                    // Continuous foreshorten (the strip tumbling about its long axis) —
                    // stays in [0.3,1], so it never pinches to nothing the way abs(cos) did.
                    let fore = 0.65 + 0.35 * cos(2.2 * age + p.phase)

                    var strip = ctx
                    strip.translateBy(x: x, y: y)
                    strip.rotate(by: .radians(rot))
                    strip.scaleBy(x: 1, y: CGFloat(fore))
                    let rect = CGRect(x: -p.size * 0.62, y: -p.size * 0.34,
                                      width: p.size * 1.24, height: p.size * 0.68)
                    strip.fill(Path(roundedRect: rect, cornerRadius: 2),
                               with: .color(p.color.opacity(alpha)))
                }
            }
        }
        .onAppear {
            start = Date()
            pieces = Self.makePieces()
        }
    }

    // Brand-weighted, low-entropy palette — mostly the steel-blues, green/terracotta
    // as occasional accents. Calmer than an even rainbow.
    private static let palette: [Color] = [
        Theme.accent, Theme.accent, Theme.accentBright, Theme.accentBright,
        Theme.allow, Theme.block, Theme.ink2
    ]

    private static func makePieces() -> [Piece] {
        (0..<70).map { i in
            // A narrow upward fan from centre — low variance so it reads as one calm
            // spray, not a chaotic explosion. Gravity is gentle, so it floats back down.
            let spread = CGFloat.random(in: -190...190)        // modest horizontal fan
            return Piece(
                vx: spread,
                vy: .random(in: -540 ... -360),                // always upward, tight range
                gravity: .random(in: 320...400),               // low → slow, smooth descent
                originX: .random(in: 0.46...0.54),             // narrow launch band
                size: .random(in: 9...12),
                spin: .random(in: -2.6...2.6),                 // slow tumble
                swayAmp: .random(in: 7...16),
                swayFreq: .random(in: 1.1...1.9),
                phase: Double(i) * 0.7,                        // deterministic spread, no sync
                delay: .random(in: 0...0.3),                   // gentle emission, not one pop
                color: palette[i % palette.count]              // even, repeatable colour cycle
            )
        }
    }
}

// MARK: - Break (the managed lapse, no shame)

public struct BreakView: View {
    let remaining: String
    var onBack: () -> Void
    public init(remaining: String, onBack: @escaping () -> Void) { self.remaining = remaining; self.onBack = onBack }

    public var body: some View {
        VStack(spacing: 20) {
            Orb(size: 96)
            Text("taking 15. that's okay.").font(Theme.rounded(30, .bold)).foregroundStyle(Theme.ink)
            Text("rest is part of the work — your place is held.")
                .font(Theme.rounded(17)).foregroundStyle(Theme.muted)
            Text(remaining).font(Theme.mono(34, .semibold)).foregroundStyle(Theme.ink)
            Button("i'm back", action: onBack).buttonStyle(ChipStyle())
        }
        .screen()
    }
}

// MARK: - Menu-bar panel (the always-there anchor)

public struct MenuPanel: View {
    @ObservedObject var vm: SessionViewModel
    @Environment(\.openWindow) private var openWindow
    var onQuit: () -> Void
    public init(vm: SessionViewModel, onQuit: @escaping () -> Void) { self.vm = vm; self.onQuit = onQuit }

    @State private var confirmStop = false

    /// Bring the main window back (we may be a hidden accessory after ⌘Q — ADR-0019) and focus it.
    /// openWindow recreates it if it was closed; makeKeyAndOrderFront re-shows an ordered-out one —
    /// together they cover both the ⌘Q-hidden and red-button-closed cases.
    private func reveal() {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: IntentfulWindow.main)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) }?.makeKeyAndOrderFront(nil)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch vm.phase {
            case .focusing, .expired:
                Text(vm.phase == .expired ? "time's up 🌱" : "focusing on")
                    .font(Theme.rounded(11, .semibold))
                    .foregroundStyle(.secondary)
                Text(vm.intentSummary)
                    .font(Theme.rounded(16, .bold))
                Text(vm.focusTimeLabel)
                    .font(Theme.rounded(13, .regular))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("i'm done ✓") { vm.done() }
                    if vm.phase == .expired {
                        Button("5 more min") { vm.extend() }
                    } else {
                        Button("take 15") { vm.takeBreak() }
                    }
                    Button("stop") { confirmStop = true }
                }
                .padding(.top, 2)
                .confirmationDialog("stop this session?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("stop session", role: .destructive) { vm.cancel() }
                    Button("keep going", role: .cancel) {}
                } message: {
                    Text("this one won't be saved.")
                }
            case .onBreak:
                Text("on a break 🎟️").font(Theme.rounded(16, .bold))
                Text(vm.breakRemainingLabel).font(Theme.rounded(13, .regular)).foregroundStyle(.secondary)
                Button("i'm back") { vm.endBreakNow() }
            case .idle:
                Text("no intent yet").font(Theme.rounded(16, .bold))
                Text("name what you're here to do").font(Theme.rounded(12, .regular)).foregroundStyle(.secondary)
                Button("open intentful", action: reveal).padding(.top, 2)
            }

            Divider()
            Button("⚙ settings") { vm.showingSettings = true; reveal() }
                .font(Theme.rounded(12, .regular))
            Button("🛠 capability debug") { vm.showingDebug = true; reveal() }
                .font(Theme.rounded(12, .regular))
            Divider()
            // ⌘Q now just hides us (menu bar + notch stay alive, ADR-0019); this is the real exit.
            Button("quit intentful") { onQuit() }
                .font(Theme.rounded(12, .regular))
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }
}

/// The id of intentful's single main window, shared by the `Window` scene and the menu-bar /
/// island reveal paths (ADR-0019 menu-bar-resident lifecycle).
public enum IntentfulWindow {
    public static let main = "main"
}

public extension Notification.Name {
    /// Posted by an AppKit reveal (e.g. the island tap) when the main window was closed and no
    /// SwiftUI scene is mounted to host `openWindow`. `RevealReceiver` (always mounted in the
    /// menu-bar label) catches it and re-opens the window. (ADR-0019.)
    static let intentfulReveal = Notification.Name("intentful.reveal")
}

/// Invisible bridge that lets a non-SwiftUI caller summon the main window. It lives in the
/// always-mounted menu-bar label, so it works even when no window exists (after a ⌘Q-hide or a
/// red-button close): it listens for `.intentfulReveal` → restores the regular policy + opens the
/// window. (ADR-0019 menu-bar-resident lifecycle.)
public struct RevealReceiver: View {
    @Environment(\.openWindow) private var openWindow
    public init() {}
    public var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onReceive(NotificationCenter.default.publisher(for: .intentfulReveal)) { _ in
                NSApp.setActivationPolicy(.regular)
                openWindow(id: IntentfulWindow.main)
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}

// MARK: - Root (live, wired to the engine)

public struct RootView: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        Group {
            if vm.showingSettings {
                SettingsView(vm: vm)
            } else if vm.showingDebug {
                DebugView(vm: vm)
            } else if vm.showingClear {
                ClearSpaceView(vm: vm)
            } else if vm.showingKeptReview {
                // Checked before `justFinished` so the review (opened from the done screen)
                // shows over it; dismissing it falls back to the done screen.
                KeptReviewView(vm: vm)
            } else if let done = vm.justFinished {
                DoneView(minutes: done.focusedMinutes, intent: done.intentSummary,
                         detours: done.detours, reclaimedHours: vm.consistency.reclaimedThisWeekMinutes / 60,
                         keptCount: vm.lastSessionKeptCount, onReviewKept: vm.reviewKept,
                         onContinue: vm.dismissDone)
            } else {
                switch vm.phase {
                case .idle:
                    // Instant swap, no animation — A→B appears immediately.
                    if vm.stage == .intent {
                        GateView(vm: vm)
                    } else {
                        ShapingView(vm: vm)
                    }
                case .focusing, .expired:
                    FocusView(intent: vm.intentSummary,
                              elapsedMin: Int(vm.elapsed / 60),
                              totalMin: vm.totalMinutes,
                              expired: vm.phase == .expired,
                              openFreely: vm.openFreely,
                              safelist: vm.safelist,
                              candidateApps: vm.installedApps,
                              candidateSites: vm.commonSites,
                              onDone: vm.done, onBreak: vm.takeBreak, onExtend: vm.extend,
                              onCancel: vm.cancel,
                              onAllow: { vm.allow($0, remember: $1) },
                              onDisallow: { vm.disallow($0) },
                              onOpen: { vm.open($0) },
                              onSettings: { vm.showingSettings = true })
                case .onBreak:
                    BreakView(remaining: vm.breakRemainingLabel, onBack: vm.endBreakNow)
                }
            }
        }
        .frame(minWidth: 780, minHeight: 640)
    }
}
