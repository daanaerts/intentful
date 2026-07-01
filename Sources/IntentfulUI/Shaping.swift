import SwiftUI
import AppKit
import IntentfulCore
import IntentfulIntelligence

/// Screen B — shape the session: how long, and which apps/sites are part of it
/// (the iOS-home-screen-style selectable grid, with real macOS icons).
public struct ShapingView: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }
    public var body: some View {
        ScrollView { ShapingContent(vm: vm) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
    }
}

/// The shaping content, separated from the ScrollView so it's snapshot-renderable.
public struct ShapingContent: View {
    @ObservedObject var vm: SessionViewModel
    @State private var showCustom = false
    @State private var customMinutes = ""
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var showAlwaysOn = false
    @State private var showAddSite = false
    @State private var newSite = ""
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(spacing: 28) {
            topbar
            head
            howLong
            spaceCard
            footer
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, 30)
    }

    // MARK: header

    private var topbar: some View {
        HStack {
            Button { vm.cancelShaping() } label: {
                Text("← change intent")
                    .font(Theme.rounded(13.5, .semibold)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 13).padding(.vertical, 8)
            }
            .buttonStyle(.plain).handCursor().backShortcut("Change intent")
            Spacer()
            Button { vm.showingSettings = true } label: {
                Text("settings ⚙").font(Theme.rounded(13.5, .semibold)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 13).padding(.vertical, 8)
            }
            .buttonStyle(.plain).handCursor()
        }
    }

    private var head: some View {
        VStack(spacing: 6) {
            Text(vm.intentLead)
                .font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.muted)
            Text(vm.shapingIntent?.summary ?? vm.draft)
                .font(Theme.rounded(30, .bold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text("only these open. everything else waits a beat.")
                .font(Theme.rounded(13.5)).foregroundStyle(Theme.faint)
        }
    }

    private var howLong: some View {
        VStack(spacing: 12) {
            Text("how long?").font(Theme.rounded(14.5, .bold)).foregroundStyle(Theme.ink)
            HStack(spacing: 8) {
                durationChip("15m", .minutes(15))
                durationChip("30m", .minutes(30))
                durationChip("45m", .minutes(45))
                durationChip("90m", .minutes(90))
                durationChip("∞", .open)
                Button("custom") { showCustom.toggle() }
                    .buttonStyle(TogglePillStyle(selected: isCustomSelected))
                if showCustom {
                    TextField("min", text: $customMinutes)
                        .frame(width: 56).textFieldStyle(.roundedBorder)
                        .onChange(of: customMinutes) { _, value in
                            if let m = Int(value), m > 0 { vm.durationChoice = .minutes(m) }
                        }
                }
            }
        }
    }

    private var isCustomSelected: Bool {
        if case .minutes(let m) = vm.durationChoice { return ![15, 30, 45, 90].contains(m) }
        return false
    }

    // MARK: the "your space" card (apps + sites in one considered surface)

    private var spaceCard: some View {
        VStack(spacing: 12) {
            Text("which apps belong?")
                .font(Theme.rounded(14.5, .bold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            VStack(spacing: 18) {
                dividerLabel("applications")
                appGrid
                alwaysOnLine
                addAppRow
                if vm.laneHasBrowser { websites }
            }
            .padding(22)
            .paperCard(Theme.Radius.cardLarge)
        }
    }

    /// A section label with a hairline rule (the mockup `.divlab`). Sentence case.
    private func dividerLabel(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(Theme.rounded(11.5, .semibold)).foregroundStyle(Theme.muted)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    private var appGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 18) {
            ForEach(currentApps, id: \.self) { app in
                AppTile(target: app, selected: vm.isAppSelected(app)) { vm.toggleApp(app) }
            }
        }
    }

    private var currentApps: [Target] {
        searchText.isEmpty ? vm.shapingDefaultApps : vm.shapingSearchResults(searchText)
    }

    @ViewBuilder private var alwaysOnLine: some View {
        if !vm.alwaysOn.isEmpty {
            VStack(spacing: 8) {
                Button { withAnimation(.easeOut(duration: 0.15)) { showAlwaysOn.toggle() } } label: {
                    Text("🔒 " + vm.alwaysOnSummary)
                        .font(Theme.rounded(11.5, .medium)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain).handCursor()
                .help("Always on: " + vm.alwaysOn.map(\.name).joined(separator: " · ") + "  (edit in Settings)")
                if showAlwaysOn {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                        ForEach(vm.alwaysOn, id: \.self) { t in
                            Text(t.name).font(Theme.rounded(11, .medium)).foregroundStyle(Theme.muted)
                                .padding(.horizontal, 10).padding(.vertical, 4).paperPill()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var addAppRow: some View {
        if showSearch {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
                TextField("search all your apps…", text: $searchText)
                    .textFieldStyle(.plain).font(Theme.rounded(13)).foregroundStyle(Theme.ink).tint(Theme.accent)
                Button { searchText = ""; showSearch = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain).handCursor()
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
            .frame(maxWidth: 300)
            .paperPill()
        } else {
            Button { showSearch = true } label: {
                Text("＋ add an app").font(Theme.rounded(12.5, .bold)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .overlay(Capsule().strokeBorder(Theme.line2,
                                                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).handCursor()
        }
    }

    // MARK: websites — only when a browser is in the lane

    private var websites: some View {
        VStack(spacing: 14) {
            dividerLabel("websites").padding(.top, 4)
            HStack(spacing: 4) {
                siteModeButton("just these", .these)
                siteModeButton("the open web", .web)
            }
            .padding(3).paperPill()

            if vm.siteMode == .these {
                siteChips
            } else {
                Text("the whole web is open for this session — your always-blocked sites still wait.")
                    .font(Theme.rounded(12.5)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
            }
        }
    }

    private func siteModeButton(_ label: String, _ mode: SiteMode) -> some View {
        Button(label) { vm.siteMode = mode }
            .buttonStyle(TogglePillStyle(selected: vm.siteMode == mode))
    }

    private var siteChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], alignment: .center, spacing: 8) {
            ForEach(vm.shapingGridSites, id: \.self) { site in
                Button { vm.toggleSite(site) } label: {
                    HStack(spacing: 5) {
                        Text("🌐").font(.system(size: 11))
                        Text(site.name).font(Theme.rounded(12, .semibold)).lineLimit(1)
                    }
                }
                .buttonStyle(TogglePillStyle(selected: vm.isSiteSelected(site)))
            }
            Button { showAddSite = true } label: {
                Text("＋ add a site").font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.line2))
            }
            .buttonStyle(.plain).handCursor()
            .popover(isPresented: $showAddSite) {
                HStack {
                    TextField("example.com", text: $newSite).textFieldStyle(.roundedBorder).frame(width: 150)
                    Button("add") { vm.addSite(newSite); newSite = ""; showAddSite = false }
                }
                .padding(12)
            }
        }
    }

    // MARK: footer

    private var footer: some View {
        HStack {
            Text("\(vm.shapingCount) things in your space")
                .font(Theme.rounded(13)).foregroundStyle(Theme.muted)
            Spacer()
            CTAButton("start intentful session →") { vm.start() }
        }
        .padding(.top, 2)
    }

    private func durationChip(_ label: String, _ choice: DurationChoice) -> some View {
        let selected: Bool
        switch choice {
        case .open: selected = vm.durationChoice == .open
        case .minutes(let m): selected = vm.durationChoice != .open && vm.effectiveMinutes == m
        case .auto: selected = false
        }
        return Button(label) { vm.durationChoice = choice }.buttonStyle(TogglePillStyle(selected: selected))
    }
}

/// One selectable app icon, iOS-home-screen style.
struct AppTile: View {
    let target: Target
    let selected: Bool
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    icon
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile).stroke(Theme.accent, lineWidth: selected ? 3 : 0))
                        .shadow(color: Theme.ink.opacity(selected ? 0.18 : 0.14),
                                radius: selected ? 5 : 3, y: 2)
                    if selected {
                        Text("✓")
                            .font(.system(size: 11, weight: .black, design: .rounded))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 18, height: 18)
                            .background(Theme.accent, in: Circle())
                            .offset(x: 6, y: -6)
                    }
                }
                Text(target.name)
                    .font(Theme.rounded(10, .medium))
                    .foregroundStyle(selected ? Theme.ink : Theme.muted)
                    .lineLimit(1).frame(maxWidth: 64)
            }
            .opacity(selected ? 1 : 0.5)
        }
        .buttonStyle(.plain).handCursor()
    }

    @ViewBuilder private var icon: some View { AppIcon(target: target) }
}

/// The app's real macOS icon (or a colored monogram fallback). Shared by the
/// shaping grid, the focus "open freely" grid, and the debug screen so they match.
struct AppIcon: View {
    let target: Target
    @ViewBuilder var body: some View {
        if target.type == .site {
            SiteTileIcon(host: target.name)   // favicon-or-globe well, sized by the parent frame
        } else if let image = AppCatalog.icon(for: target) {
            Image(nsImage: image).resizable()
        } else {
            // Flat accent monogram fallback — no gradient, no purple (anti-slop, ADR-0013).
            RoundedRectangle(cornerRadius: Theme.Radius.tile)
                .fill(Theme.accent)
                .overlay(Text(target.name.prefix(1))
                    .font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.onAccent))
        }
    }
}
