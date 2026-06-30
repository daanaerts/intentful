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
            .background(Theme.paper)
    }
}

/// The settings content, split from the ScrollView so it's snapshot-renderable.
public struct SettingsContent: View {
    @ObservedObject var vm: SessionViewModel
    /// Which tier's add-picker is open (nil = none). Drives the `.sheet`.
    @State private var addingTier: StandingTier?
    public init(vm: SessionViewModel) { self.vm = vm }

    // The settings page IS the mockup (mockups/theme-a-settings.html, the UI source of
    // truth): two editorial sections — mode + the two lists you curate (always allowed /
    // block list), each an app-icon grid. The grey "one breath" zone is NOT surfaced
    // (it's behavior, not a setting — ADR-0017 / ADR-0011); timing lives in the footer.
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topbar
            VStack(alignment: .leading, spacing: 0) {
                modeSection
                hairline
                listsSection
                hairline
                memorySection
                footer
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.bottom, 60)
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .sheet(item: $addingTier) { tier in
            StandingAddSheet(vm: vm, tier: tier) { addingTier = nil }
        }
    }

    private var hairline: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    private var topbar: some View {
        HStack(spacing: 14) {
            Button { vm.showingSettings = false } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    Text("back").font(Theme.rounded(14, .semibold))
                }
                .foregroundStyle(Theme.ink2).padding(.vertical, 6).padding(.horizontal, 4)
            }
            .buttonStyle(.plain).handCursor().backShortcut("Back")
            Text("settings").font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.muted)
            Spacer()
            Circle().fill(Theme.accent).opacity(0.85).frame(width: 15, height: 15)
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .overlay(alignment: .bottom) { hairline }
        .padding(.bottom, 8)
    }

    // MARK: mode

    private var modeSection: some View {
        section("mode") {
            HStack(spacing: 14) {
                modeCard(icon: "person.2", title: "companion", soon: false,
                         desc: "runs alongside your mac. you stay in charge.",
                         selected: vm.operatingMode == .companion) { vm.operatingMode = .companion }
                modeCard(icon: "door.left.hand.open", title: "gate", soon: true,
                         desc: "the doorway — name an intent before anything opens.",
                         selected: vm.operatingMode == .gate) { vm.operatingMode = .gate }
            }
        }
    }

    // MARK: the two lists you curate (ADR-0017)

    private var listsSection: some View {
        section("your lists") {
            VStack(alignment: .leading, spacing: 0) {
                listZone(icon: "lock.open", name: "always allowed", items: vm.safelist, tier: .allow, top: false)
                listZone(icon: "minus.circle", name: "block list", items: vm.blocklist, tier: .block, top: true)
            }
        }
    }

    private func listZone(icon: String, name: String, items: [Target], tier: StandingTier, top: Bool) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.tile)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.line2))
                    Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink2)
                }
                .frame(width: 30, height: 30)
                Text(name).font(Theme.rounded(13.5, .bold)).foregroundStyle(Theme.ink).padding(.top, 5)
            }
            // Fixed 76pt cells packed to the leading edge (not stretched), then pulled
            // left 11pt so the first 54pt icon (centered in its cell) sits flush with the
            // section edge — matches the mockup's `auto-fill 76px · justify-start · -11px`.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 76), spacing: 14, alignment: .leading)],
                      alignment: .leading, spacing: 22) {
                ForEach(items, id: \.self) { t in
                    SettingsListCell(target: t) { vm.removeFromStanding(t) }
                }
                SettingsAddCell { addingTier = tier }
            }
            .padding(.leading, -11)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
        .overlay(alignment: .top) { if top { hairline } }
    }

    // MARK: memory (what intentful has learned — transparency + a forget control)

    private var memorySection: some View {
        section("memory") {
            VStack(alignment: .leading, spacing: 12) {
                Text("the picks intentful has learned, per kind of intent. yours to forget.")
                    .font(Theme.rounded(12.5, .medium)).foregroundStyle(Theme.ink2)
                if vm.learnedMappings.isEmpty {
                    Text("nothing yet — shape a few sessions and it’ll fill in.")
                        .font(Theme.rounded(12.5)).foregroundStyle(Theme.muted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(vm.learnedMappings.enumerated()), id: \.element.key) { i, m in
                            if i > 0 { hairline }
                            HStack(spacing: 12) {
                                Text(m.key).font(Theme.rounded(13, .bold)).foregroundStyle(Theme.ink)
                                    .frame(width: 110, alignment: .leading)
                                Text(learnedSummary(m)).font(Theme.rounded(12)).foregroundStyle(Theme.muted)
                                    .lineLimit(1).truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("forget") { vm.forgetLearned(key: m.key) }
                                    .buttonStyle(.plain).handCursor()
                                    .font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
                            }
                            .padding(.vertical, 11)
                        }
                    }
                }
            }
        }
    }

    private func learnedSummary(_ m: LearnedMapping) -> String {
        let parts = m.allow.map(\.name) + m.block.map { "−" + $0.name }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    // MARK: footer

    private var footer: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text("100% on-device").font(Theme.rounded(12.5, .medium)).foregroundStyle(Theme.ink2)
            }
            Text("session 45m · break 15m").font(Theme.mono(11)).foregroundStyle(Theme.faint)
            Spacer()
            ghost("export"); ghost("reset")
        }
        .padding(.top, 30)
        .overlay(alignment: .top) { hairline }
    }

    private func ghost(_ label: String) -> some View {
        Button {} label: {
            Text(label).font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip).stroke(Theme.line2))
        }
        .buttonStyle(.plain).handCursor()
    }

    // MARK: building blocks

    /// An editorial section: a mono uppercase eyebrow over its content, generous vertical rhythm.
    private func section<Content: View>(_ eyebrow: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(eyebrow).font(Theme.mono(11, .semibold)).tracking(1.6)
                .textCase(.uppercase).foregroundStyle(Theme.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 30)
    }

    private func modeCard(icon: String, title: String, soon: Bool, desc: String,
                          selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(selected ? Theme.accent : Theme.line2))
                        Image(systemName: icon).font(.system(size: 15, weight: .medium))
                            .foregroundStyle(selected ? Theme.accent : Theme.ink2)
                    }
                    .frame(width: 30, height: 30)
                    Text(title).font(Theme.rounded(15, .bold)).foregroundStyle(Theme.ink)
                    if soon {
                        Text("soon").font(Theme.mono(9.5, .semibold)).tracking(0.8).textCase(.uppercase)
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.accent))
                    }
                }
                Text(desc).font(Theme.rounded(12.5, .medium)).foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(selected ? AnyShapeStyle(Theme.accentSoft) : AnyShapeStyle(Theme.tile),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(selected ? Theme.accent : Theme.line2, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// One member of a curated list — an app's real icon (ADR-0005) or a site globe-well,
/// its name below, a remove cross on hover. The iOS-home / macOS-Applications language
/// from the mockup.
struct SettingsListCell: View {
    let target: Target
    let onRemove: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                icon.frame(width: 54, height: 54)
                if hovered {
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Theme.card).frame(width: 19, height: 19)
                            .background(Theme.ink2, in: Circle())
                            .overlay(Circle().stroke(Theme.paper, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain).handCursor()
                    .offset(x: 27, y: -6)
                }
            }
            .frame(width: 54, height: 54)
            Text(target.name).font(Theme.rounded(11.5, .medium)).foregroundStyle(Theme.ink2)
                .lineLimit(1).truncationMode(.tail).frame(maxWidth: 74)
        }
        .frame(width: 76)
        .onHover { hovered = $0 }
        .help("remove \(target.name)")
    }

    @ViewBuilder private var icon: some View {
        if target.type == .site {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.tile)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line2))
                Image(systemName: "globe").font(.system(size: 24, weight: .regular)).foregroundStyle(Theme.ink2)
            }
        } else {
            AppIcon(target: target).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

/// The dashed "add" tile that closes each grid — same footprint as a real cell.
struct SettingsAddCell: View {
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hovered ? Theme.accent : Theme.line2,
                                  style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .overlay(Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(hovered ? Theme.accent : Theme.muted))
                    .frame(width: 54, height: 54)
                Text("add").font(Theme.rounded(11.5, .medium))
                    .foregroundStyle(hovered ? Theme.accent : Theme.muted)
            }
            .frame(width: 76)
        }
        .buttonStyle(.plain).handCursor()
        .onHover { hovered = $0 }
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
        .background(Theme.paper)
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
        case .allow:   return ("add an essential", "apps and sites that join every session — never any friction.")
        case .block:   return ("add to your block list", "apps and sites you’ve decided don’t belong in a session — closed for the whole session.")
        }
    }
}
