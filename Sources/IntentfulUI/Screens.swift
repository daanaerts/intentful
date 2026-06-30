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

    @State private var showAdd = false
    @State private var confirmStop = false

    public init(intent: String, elapsedMin: Int, totalMin: Int?, expired: Bool,
                openFreely: [Target] = [], safelist: [Target] = [],
                candidateApps: [Target] = [], candidateSites: [Target] = [],
                onDone: @escaping () -> Void, onBreak: @escaping () -> Void, onExtend: @escaping () -> Void,
                onCancel: @escaping () -> Void = {},
                onAllow: @escaping (Target, Bool) -> Void = { _, _ in },
                onDisallow: @escaping (Target) -> Void = { _ in },
                onOpen: @escaping (Target) -> Void = { _ in }) {
        self.intent = intent; self.elapsedMin = elapsedMin; self.totalMin = totalMin; self.expired = expired
        self.openFreely = openFreely; self.safelist = safelist
        self.candidateApps = candidateApps; self.candidateSites = candidateSites
        self.onDone = onDone; self.onBreak = onBreak; self.onExtend = onExtend; self.onCancel = onCancel
        self.onAllow = onAllow; self.onDisallow = onDisallow; self.onOpen = onOpen
    }

    public var body: some View {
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
                CTAButton("✓ i'm done", action: onDone)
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
    }

    // The session's open apps + sites as large, tappable tiles, with a trailing
    // (+) to add one mid-session — reuses the same picker as shaping/settings.
    private var sessionTray: some View {
        FlowLayout(spacing: 14, rowSpacing: 16) {
            ForEach(allowedApps + allowedSites, id: \.self) { target in
                SessionTile(target: target, onOpen: { onOpen(target) }, onRemove: { onDisallow(target) })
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

/// A session app/site on the Focus screen, iOS-home-screen style (same look as the
/// shaping grid): tap the icon to open it now, the × badge to drop it from the
/// session. Apps carry their real macOS icon; sites show the globe well (ADR-0005).
struct SessionTile: View {
    let target: Target
    var onOpen: () -> Void
    var onRemove: () -> Void
    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    icon
                        .frame(width: 58, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile))
                        .shadow(color: Theme.ink.opacity(0.15), radius: 3, y: 2)
                    Button(action: onRemove) {
                        Text("×")
                            .font(.system(size: 11, weight: .black, design: .rounded))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 18, height: 18)
                            .background(Theme.ink.opacity(0.55), in: Circle())
                            .overlay(Circle().stroke(Theme.onAccent.opacity(0.5)))
                    }
                    .buttonStyle(.plain).handCursor()
                    .offset(x: 6, y: -6)
                    .help("remove from session")
                }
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
                              onOpen: { vm.open($0) })
                case .onBreak:
                    BreakView(remaining: vm.breakRemainingLabel, onBack: vm.endBreakNow)
                }
            }
        }
        .frame(minWidth: 780, minHeight: 640)
    }
}
