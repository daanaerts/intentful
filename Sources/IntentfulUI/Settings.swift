import SwiftUI
import IntentfulCore

/// The ⚙ settings screen. Wired where it maps onto the engine (control mode,
/// enforcement intensity, the three standing lists, "when you start", learned
/// picks); anything not yet enforced is marked 🚧 so real vs stub is obvious.
public struct SettingsView: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }
    public var body: some View {
        ScrollView { SettingsContent(vm: vm) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
    }
}

/// The settings content, split from the ScrollView so it's snapshot-renderable.
public struct SettingsContent: View {
    @ObservedObject var vm: SessionViewModel
    /// Which tier's add-picker is open (nil = none). Drives the `.sheet`.
    @State private var addingTier: StandingTier?
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(spacing: 18) {
            topbar
            controlCard          // the big one (→ onboarding later)
            intensityCard
            standingCard
            whenYouStartCard
            timingCard
            rememberCard
            onDevice
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, 24)
        .sheet(item: $addingTier) { tier in
            StandingAddSheet(vm: vm, tier: tier) { addingTier = nil }
        }
    }

    private var topbar: some View {
        HStack {
            Button { vm.showingSettings = false } label: {
                Text("← back").font(Theme.rounded(13.5, .semibold)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 13).padding(.vertical, 8)
            }
            .buttonStyle(.plain).handCursor()
            Spacer()
            Text("settings").font(Theme.rounded(21, .bold)).foregroundStyle(Theme.ink)
            Spacer()
            Color.clear.frame(width: 64, height: 1)
        }
    }

    // MARK: how much control (the hero)

    private var controlCard: some View {
        card {
            cardTitle("how much control do you want?")
            cardDesc("the big one. how present should intentful be? change it anytime.")
            HStack(spacing: 12) {
                choiceCard(emoji: "🤝", title: "companion", tag: "recommended to start",
                           desc: "runs alongside your mac and nudges you when you drift. you stay in charge.",
                           selected: vm.operatingMode == .companion) { vm.operatingMode = .companion }
                choiceCard(emoji: "🚪", title: "gate 🚧", tag: "coming soon",
                           desc: "the doorway to your mac — set an intent on startup before anything opens. (not enforced yet.)",
                           selected: vm.operatingMode == .gate) { vm.operatingMode = .gate }
            }
        }
    }

    // MARK: enforcement intensity

    private var intensityCard: some View {
        card {
            cardTitle("when you veer off-path")
            cardDesc("what happens when you reach for something outside your space.")
            HStack(spacing: 8) {
                optionPill("gentle 🚧", sub: "a soft nudge", selected: vm.enforcementIntensity == .gentle) { vm.enforcementIntensity = .gentle }
                optionPill("friction", sub: "a warm timed pause", selected: vm.enforcementIntensity == .friction) { vm.enforcementIntensity = .friction }
                optionPill("hard block 🚧", sub: "a wall until you stop", selected: vm.enforcementIntensity == .hard) { vm.enforcementIntensity = .hard }
            }
        }
    }

    // MARK: standing rules (allow / suspend / block)

    private var standingCard: some View {
        card {
            cardTitle("your standing rules")
            cardDesc("apply to every session, on top of whatever you shape. tap a chip to remove it.")
            standingGroup("✅ always allow", "your essentials", vm.safelist, tier: .allow)
            standingGroup("⏸ always suspend", "hidden while you focus (reversible)", vm.suspendList, tier: .suspend)
            standingGroup("🐇 rabbit-holes", "the stuff that pulls you — slowed to a warm pause every session, never a wall", vm.blocklist, tier: .block)
        }
    }

    private func standingGroup(_ title: String, _ sub: String, _ items: [Target], tier: StandingTier) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(Theme.rounded(12, .bold)).foregroundStyle(Theme.ink)
                Text("· " + sub).font(Theme.rounded(11)).foregroundStyle(Theme.muted)
            }
            FlowChips {
                ForEach(items, id: \.self) { t in
                    Button { vm.removeFromStanding(t) } label: {
                        HStack(spacing: 5) {
                            // Apps always carry their real icon (never text-only — ADR-0005); sites show the globe.
                            if t.type == .site {
                                Text("🌐").font(Theme.rounded(11))
                            } else {
                                AppIcon(target: t).frame(width: 15, height: 15)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            Text(t.name).font(Theme.rounded(12, .semibold))
                            Text("×").font(Theme.rounded(12, .bold)).foregroundStyle(Theme.muted)
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 11).padding(.vertical, 6).paperPill()
                    }
                    .buttonStyle(.plain).handCursor()
                    .help("Remove from \(title)")
                }
                Button { addingTier = tier } label: {
                    Text("＋ add")
                        .font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(Theme.line2,
                                                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
                .buttonStyle(.plain).handCursor()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: when you start

    private var whenYouStartCard: some View {
        card {
            cardTitle("when you start a session")
            cardDesc("what to do with open apps that aren’t in your space.")
            HStack(spacing: 8) {
                optionPill("ask me", sub: "show the clear screen", selected: vm.clearOnStartChoice == .ask) { vm.clearOnStartChoice = .ask }
                optionPill("suspend", sub: "hide, reversible", selected: vm.clearOnStartChoice == .suspend) { vm.clearOnStartChoice = .suspend }
                optionPill("quit", sub: "graceful", selected: vm.clearOnStartChoice == .quit) { vm.clearOnStartChoice = .quit }
                optionPill("nothing", sub: "leave as-is", selected: vm.clearOnStartChoice == .nothing) { vm.clearOnStartChoice = .nothing }
            }
        }
    }

    // MARK: timing (display-only stub for now)

    private var timingCard: some View {
        card {
            HStack(spacing: 6) {
                cardTitle("timing")
                Text("🚧 not editable yet").font(Theme.rounded(11)).foregroundStyle(Theme.faint)
            }
            cardDesc("gentle pause 30s · rabbit-hole pause 90s · default 45m · break 15m.")
        }
    }

    // MARK: what intentful remembers

    private var rememberCard: some View {
        card {
            cardTitle("🧠 what intentful remembers")
            cardDesc("the picks it’s learned per kind of intent. tap forget to clear one.")
            if vm.learnedMappings.isEmpty {
                Text("nothing learned yet — shape a few sessions and it’ll fill in.")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.muted)
            } else {
                ForEach(vm.learnedMappings, id: \.key) { m in
                    HStack(spacing: 10) {
                        Text(m.key).font(Theme.rounded(12.5, .bold)).foregroundStyle(Theme.ink)
                        Text(learnedSummary(m)).font(Theme.rounded(11.5)).foregroundStyle(Theme.muted)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Button("forget") { vm.forgetLearned(key: m.key) }
                            .buttonStyle(.plain).handCursor()
                            .font(Theme.rounded(11.5, .semibold)).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .paperCard(Theme.Radius.chip)
                }
            }
        }
    }

    private func learnedSummary(_ m: LearnedMapping) -> String {
        let parts = m.allow.map(\.name) + m.block.map { "−" + $0.name }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var onDevice: some View {
        HStack(spacing: 8) {
            Text("🔒 100% on-device · nothing leaves your mac").font(Theme.rounded(12)).foregroundStyle(Theme.muted)
            Text("· export 🚧 · reset 🚧").font(Theme.rounded(12)).foregroundStyle(Theme.faint)
        }
        .padding(.top, 2)
    }

    // MARK: building blocks

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .paperCard()
    }
    private func cardTitle(_ s: String) -> some View {
        Text(s).font(Theme.rounded(15, .bold)).foregroundStyle(Theme.ink)
    }
    private func cardDesc(_ s: String) -> some View {
        Text(s).font(Theme.rounded(12)).foregroundStyle(Theme.muted)
    }

    private func choiceCard(emoji: String, title: String, tag: String, desc: String,
                            selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(emoji) \(title)").font(Theme.rounded(14, .bold)).foregroundStyle(Theme.ink)
                Text(desc).font(Theme.rounded(11.5)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(tag).font(Theme.rounded(9.5, .bold)).foregroundStyle(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(selected ? AnyShapeStyle(Theme.accentSoft) : AnyShapeStyle(Theme.tile),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card)
                .stroke(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.line2),
                        lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain).handCursor()
    }

    private func optionPill(_ title: String, sub: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title).font(Theme.rounded(12.5, .bold))
                Text(sub).font(Theme.rounded(9.5, .medium)).foregroundStyle(Theme.faint)
            }
            .foregroundStyle(selected ? Theme.accent : Theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11).padding(.horizontal, 8)
            .background(selected ? AnyShapeStyle(Theme.accentSoft) : AnyShapeStyle(Theme.tile),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip)
                .stroke(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.line2),
                        lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// A minimal wrapping row of chips (HStack-with-wrap), so standing-list chips flow.
struct FlowChips<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        // adaptive grid gives a simple wrap without a custom Layout
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], alignment: .leading, spacing: 6) {
            content
        }
    }
}

/// The add-picker for a standing list — same iOS-grid language as the shaping
/// screen (real macOS icons via `AppTile`), tier-scoped copy. Multi-select apps,
/// or add a website, then commit. Writes through `vm.addToStanding`.
public struct StandingAddSheet: View {
    @ObservedObject var vm: SessionViewModel
    let tier: StandingTier
    var onClose: () -> Void

    @State private var mode = 0           // 0 = apps, 1 = website
    @State private var query = ""
    @State private var picked: Set<Target> = []
    @State private var host = ""

    public init(vm: SessionViewModel, tier: StandingTier, onClose: @escaping () -> Void) {
        self.vm = vm; self.tier = tier; self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Picker("", selection: $mode) {
                Text("apps").tag(0)
                Text("website").tag(1)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 220)

            if mode == 0 { appPicker } else { sitePicker }

            footer
        }
        .padding(22)
        .frame(width: 480, height: 560)
        .background(Theme.bg)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(copy.title).font(Theme.rounded(19, .bold)).foregroundStyle(Theme.ink)
            Text(copy.desc).font(Theme.rounded(12.5)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appPicker: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
                TextField("search your apps…", text: $query)
                    .textFieldStyle(.plain).font(Theme.rounded(13)).foregroundStyle(Theme.ink).tint(Theme.accent)
            }
            .padding(.horizontal, 13).padding(.vertical, 9).paperPill()

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 16) {
                    ForEach(vm.shapingSearchResults(query), id: \.self) { app in
                        AppTile(target: app, selected: picked.contains(app)) { toggle(app) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var sitePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("🌐").font(.system(size: 13))
                TextField("example.com", text: $host)
                    .textFieldStyle(.plain).font(Theme.rounded(14)).foregroundStyle(Theme.ink).tint(Theme.accent)
                    .onSubmit { commitSite() }
            }
            .padding(.horizontal, 13).padding(.vertical, 11).paperPill()
            if !vm.commonSites.isEmpty {
                Text("or pick a common one").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.faint)
                FlowChips {
                    ForEach(vm.commonSites, id: \.self) { s in
                        Button { host = s.name; commitSite() } label: {
                            Text("🌐 " + s.name).font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 11).padding(.vertical, 6).paperPill()
                        }
                        .buttonStyle(.plain).handCursor()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var footer: some View {
        HStack {
            Button("cancel") { onClose() }
                .buttonStyle(.plain).handCursor()
                .font(Theme.rounded(13.5, .semibold)).foregroundStyle(Theme.muted)
            Spacer()
            if mode == 0 {
                CTAButton(picked.isEmpty ? "add" : "add \(picked.count)") { commitApps() }
                    .opacity(picked.isEmpty ? 0.5 : 1)
            }
        }
    }

    private func toggle(_ t: Target) {
        if picked.contains(t) { picked.remove(t) } else { picked.insert(t) }
    }
    private func commitApps() {
        guard !picked.isEmpty else { return }
        picked.forEach { vm.addToStanding($0, tier: tier) }
        onClose()
    }
    private func commitSite() {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return }
        vm.addToStanding(.site(host: h), tier: tier)
        onClose()
    }

    private var copy: (title: String, desc: String) {
        switch tier {
        case .allow:   return ("add an essential", "apps and sites that join every session — never gated.")
        case .suspend: return ("add to always-suspend", "hidden while you focus. reversible — nothing is lost.")
        case .block:   return ("add a rabbit-hole", "the stuff that pulls you. slowed to a warm pause every session — escapable, never a wall.")
        }
    }
}
