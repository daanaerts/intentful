import SwiftUI
import IntentfulCore

// MARK: - Gate (the home shelf — "what are you here to do?")

/// Which favourite the create/edit sheet is for (nil case = a fresh one).
enum FavSheet: Identifiable {
    case new
    case edit(Favourite)
    var id: String { if case .edit(let f) = self { return f.id.uuidString } else { return "new" } }
    var target: Favourite? { if case .edit(let f) = self { return f } else { return nil } }
}

public struct GateView: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        ScrollView {
            HomeContent(vm: vm).padding(.vertical, Theme.Space.xl)
        }
        .background(Theme.bg)
    }
}

/// The home content, split out (like ShapingContent/SettingsContent) so the
/// ImageRenderer snapshot can draw it without a live ScrollView.
public struct HomeContent: View {
    @ObservedObject var vm: SessionViewModel
    @State private var favSheet: FavSheet?
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(spacing: 20) {
            // Orb sits high — small + calm, above the prompt (was a big centred orb).
            Orb(size: 76)
            Text("what are you here to do?")
                .font(Theme.rounded(27, .bold)).foregroundStyle(Theme.ink)

            inputField

            // The moment you start typing, the lane is shaped inline — the default
            // action is just "start", no Screen-B detour (AI-SHAPING S1). The shelf
            // recedes while a draft is in flight.
            if vm.inlineLane != nil {
                inlineShape
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                VStack(spacing: 22) {
                    if !vm.favourites.isEmpty {
                        section("favourites") {
                            ForEach(vm.favourites) { fav in
                                FavouriteRow(fav: fav, minutesToday: vm.minutesToday(for: fav),
                                             onStart: { vm.startFavourite(fav) },
                                             onEdit: { favSheet = .edit(fav) },
                                             onRemove: { vm.removeFavourite(fav.id) })
                            }
                            AddFavouriteRow { favSheet = .new }
                        }
                    } else {
                        // Brand-new user: invite the first favourite + a couple of examples.
                        VStack(spacing: 10) {
                            AddFavouriteRow { favSheet = .new }
                            if vm.homeRecents.isEmpty { exampleChips }
                        }
                    }

                    if !vm.homeRecents.isEmpty {
                        section("↺ history") {
                            ForEach(vm.homeRecents, id: \.endedAt) { s in
                                RecentRow(session: s) { vm.draft = s.intentSummary; vm.shape() }
                            }
                        }
                    }
                }
                .frame(maxWidth: 560)
            }

            utilityBar.padding(.top, 6)
        }
        .animation(.easeOut(duration: 0.22), value: vm.inlineLane != nil)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Space.xxl)
        .sheet(item: $favSheet) { s in
            AddFavouriteSheet(vm: vm, existing: s.target) { favSheet = nil }
        }
    }

    // The input — detached, with the clear "shape it →" button right at the top.
    private var inputField: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .leading) {
                if vm.draft.isEmpty {
                    Text("name it… e.g. write the Q3 memo for 45 min")
                        .font(Theme.rounded(17, .semibold)).foregroundStyle(Theme.faint)
                }
                TextField("", text: $vm.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.rounded(17, .semibold))
                    .foregroundStyle(Theme.ink).tint(Theme.accent)
                    .onSubmit { vm.shape() }
                    .onChange(of: vm.draft) { vm.refreshInline() }
            }
            Button { vm.shape() } label: {
                Text("shape it →")
                    .font(Theme.rounded(14, .bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
            }
            .buttonStyle(.plain).handCursor()
            .opacity(vm.draft.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .paperCard(Theme.Radius.field)
        // The one place a soft neutral shadow is allowed — to lift the field (ADR-0013).
        .shadow(color: Theme.ink.opacity(0.10), radius: 24, y: 12)
        .frame(maxWidth: 540)
    }

    // MARK: Inline shaped lane (AI-SHAPING S1) — the session assembles itself under
    // the field as you type. Show-don't-tell (ADR-0011): no narration, no "shaped
    // this" line — the chips ARE the shaping. Form follows mockups/theme-a-typing.html:
    // a flow of the duration + real-icon tiles + site globes + a ＋ to add more, then
    // the one accent action. Confidence is still computed (it steers the rules), it's
    // just not announced.
    @ViewBuilder private var inlineShape: some View {
        if let lane = vm.inlineLane {
            VStack(alignment: .leading, spacing: 14) {
                if vm.inlineApps.isEmpty && vm.inlineSites.isEmpty {
                    Text("no apps or sites yet — add what you need, or just start")
                        .font(Theme.rounded(13)).foregroundStyle(Theme.muted)
                } else {
                    InlineFlow(spacing: 9, lineSpacing: 9) {
                        Text(Self.durationText(lane.intent))
                            .font(Theme.mono(12.5, .bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                        ForEach(vm.inlineApps, id: \.self) { app in
                            InlineToolChip(target: app) { vm.removeInlineApp(app) }
                        }
                        ForEach(vm.inlineSites, id: \.self) { site in
                            InlineToolChip(target: site) { vm.removeInlineSite(site) }
                        }
                        Button { vm.shape() } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.muted)
                                .frame(width: 34, height: 34)
                                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                    .strokeBorder(Theme.line2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        }
                        .buttonStyle(.plain).handCursor().help("add an app or site")
                    }
                }

                Button { vm.startInline() } label: {
                    Text("start intentful session")
                        .font(Theme.rounded(14, .bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                }
                .buttonStyle(.plain).handCursor()
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(.horizontal, 2)
        }
    }

    /// The planned length, set in mono — the one figure the inline lane states.
    static func durationText(_ intent: Intent) -> String {
        guard let d = intent.plannedDuration else { return "open-ended" }
        return "\(Int(d / 60)) min"
    }

    private var exampleChips: some View {
        HStack(spacing: 9) {
            ChipButton("🧠 Q3 memo · 45m") { vm.draft = "write the Q3 memo for 45 min" }
            ChipButton("✉️ inbox · 30m") { vm.draft = "reply to emails for 30 min" }
            ChipButton("🌴 free play") { vm.draft = "15 min free play" }
        }
    }

    // Settings is now a LABELLED bottom bar — no more tiny top-right gear.
    private var utilityBar: some View {
        HStack(spacing: 10) {
            UtilPill(title: "⚙ settings") { vm.showingSettings = true }
            UtilPill(title: "🛠 debug", ghost: true) { vm.showingDebug = true }
            Spacer()
            JailFreeCard { vm.takeBreak() }
        }
        .frame(maxWidth: 560)
        .padding(.top, 12)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    @ViewBuilder private func section<Content: View>(_ title: String, hint: String? = nil,
                                                     @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title).font(Theme.rounded(13, .bold)).foregroundStyle(Theme.muted)
                if let hint {
                    Spacer()
                    Text(hint).font(Theme.rounded(11.5, .medium)).foregroundStyle(Theme.faint)
                }
            }
            .padding(.horizontal, 2)
            rows()
        }
    }
}

// MARK: - Home rows

/// A pick in the inline shaped lane: its real app icon (ADR-0005) or a site globe,
/// with a one-tap remove (the inline ＋/－). Adding deeper is the "shape it →" escape.
struct InlineToolChip: View {
    let target: Target
    var onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            tile
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.card, Theme.ink2)
            }
            .buttonStyle(.plain).handCursor()
            .opacity(hovering ? 1 : 0)
            .offset(x: 5, y: -5)
        }
        .help("remove \(target.name)")
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var tile: some View {
        if target.type == .app {
            AppIcon(target: target)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        } else {
            // a website: the globe in a tile well + its domain (ADR-0005)
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                    .frame(width: 22, height: 22)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(target.name).font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.ink2)
            }
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
            .cardSurface(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
    }
}

/// A minimal flow layout — lays children left-to-right, wrapping to the next line
/// when the row is full. Used by the inline shaped lane so the duration + app tiles
/// + site chips + ＋ reflow instead of clipping. (No first-party flow in SwiftUI.)
struct InlineFlow: Layout {
    var spacing: CGFloat = 9
    var lineSpacing: CGFloat = 9

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW { x = 0; y += lineH + lineSpacing; lineH = 0 }
            x += s.width + spacing
            lineH = max(lineH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxW = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW { x = 0; y += lineH + lineSpacing; lineH = 0 }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                    anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}

/// A cultivated favourite: big pickable glyph, intent name, caption-less member app
/// icons (ADR-0005), and today's banked credit. Tap the row to start it.
struct FavouriteRow: View {
    let fav: Favourite
    let minutesToday: Int
    var onStart: () -> Void
    var onEdit: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(fav.glyph.isEmpty ? "⭑" : fav.glyph)
                .font(.system(size: 25))
                .frame(width: 50, height: 50)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line2))

            VStack(alignment: .leading, spacing: 7) {
                Text(fav.name).font(Theme.rounded(16.5, .bold)).foregroundStyle(Theme.ink).lineLimit(1)
                if !fav.targets.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(fav.targets.prefix(5)), id: \.self) { MemberIcon(target: $0) }
                        if fav.targets.count > 5 {
                            Text("+\(fav.targets.count - 5)")
                                .font(Theme.rounded(11, .bold)).foregroundStyle(Theme.muted)
                                .frame(width: 24, height: 24)
                                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                        }
                    }
                }
            }
            Spacer(minLength: 8)

            // Banked credit — additive, never a target. Nothing shows until earned.
            if minutesToday > 0 {
                (Text("\(minutesToday)").font(Theme.mono(13, .semibold)).foregroundStyle(Theme.ink)
                 + Text(" min today").font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.muted))
            }

            Menu {
                Button("edit", action: onEdit)
                Button("remove", role: .destructive, action: onRemove)
            } label: {
                Text("⋯").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.faint)
                    .frame(width: 26, height: 30)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .fixedSize().handCursor()
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .paperCard(Theme.Radius.card)
        .contentShape(Rectangle())
        .onTapGesture(perform: onStart)
        .handCursor()
    }
}

/// A finished session, shown in the SAME row language as favourites (dimmed, ↺).
struct RecentRow: View {
    let session: CompletedSession
    var onResume: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Text("↺").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(Theme.muted)
                .frame(width: 50, height: 50)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.line2))
            VStack(alignment: .leading, spacing: 7) {
                Text(session.intentSummary).font(Theme.rounded(15.5, .bold)).foregroundStyle(Theme.ink).lineLimit(1)
                if !session.targets.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(session.targets.prefix(5)), id: \.self) { MemberIcon(target: $0) }
                        if session.targets.count > 5 {
                            Text("+\(session.targets.count - 5)")
                                .font(Theme.rounded(11, .bold)).foregroundStyle(Theme.muted)
                                .frame(width: 24, height: 24)
                                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            (Text(prefix + " · ").font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.muted)
             + Text("\(session.focusedMinutes) min").font(Theme.mono(12, .semibold)).foregroundStyle(Theme.muted))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .paperCard(Theme.Radius.card)
        .opacity(0.82)
        .contentShape(Rectangle())
        .onTapGesture(perform: onResume)
        .handCursor()
    }
    private var prefix: String {
        let cal = Calendar.current
        if cal.isDateInToday(session.endedAt) { return "last time" }
        if cal.isDateInYesterday(session.endedAt) { return "yesterday" }
        return "earlier"
    }
}

/// The dashed "＋ add a favourite" row that invites cultivation.
struct AddFavouriteRow: View {
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 11) {
                Text("＋").font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(Theme.muted)
                Text("add a favourite").font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.muted)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card)
                .strokeBorder(Theme.line2, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// A member app icon (real macOS icon) or the globe for a site — no caption.
struct MemberIcon: View {
    let target: Target
    var body: some View {
        Group {
            if target.type == .app {
                AppIcon(target: target).frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            } else {
                Text("🌐").font(.system(size: 12)).frame(width: 24, height: 24)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
            }
        }
        .shadow(color: Theme.ink.opacity(0.12), radius: 2, y: 1)
        .help(target.name)
    }
}

/// A small labelled utility pill for the bottom bar.
struct UtilPill: View {
    let title: String
    var ghost: Bool = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.muted)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .paperPill(fill: ghost ? nil : Theme.card, border: ghost ? nil : Theme.line2)
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// A plain translucent chip (the brand-new-user examples).
struct ChipButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View { Button(title, action: action).buttonStyle(ChipStyle()) }
}

// MARK: - Add / edit a favourite

struct AddFavouriteSheet: View {
    @ObservedObject var vm: SessionViewModel
    let existing: Favourite?
    var onClose: () -> Void

    @State private var glyph: String
    @State private var name: String
    @State private var picks: [Target]
    @State private var query = ""

    init(vm: SessionViewModel, existing: Favourite?, onClose: @escaping () -> Void) {
        self.vm = vm; self.existing = existing; self.onClose = onClose
        _glyph = State(initialValue: existing?.glyph ?? "⭑")
        _name = State(initialValue: existing?.name ?? "")
        _picks = State(initialValue: existing?.targets ?? [])
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "new favourite" : "edit favourite")
                .font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)

            // glyph picker
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SessionViewModel.favouriteGlyphs, id: \.self) { g in
                        Button { glyph = g } label: {
                            Text(g).font(.system(size: 22))
                                .frame(width: 42, height: 42)
                                .background(glyph == g ? AnyShapeStyle(Theme.accent)
                                                       : AnyShapeStyle(Theme.card),
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card)
                                    .stroke(glyph == g ? Color.clear : Theme.line2))
                        }
                        .buttonStyle(.plain).handCursor()
                    }
                }
                .padding(.horizontal, 1)
            }

            // name
            TextField("", text: $name, prompt: Text("name it — e.g. catch up on inbox")
                        .foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.ink).tint(Theme.accent)
                .padding(.horizontal, 13).padding(.vertical, 11)
                .paperCard(Theme.Radius.chip)

            // apps
            Text("which apps belong?").font(Theme.rounded(12.5, .bold)).foregroundStyle(Theme.muted)
            TextField("", text: $query, prompt: Text("search apps").foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(Theme.rounded(13)).foregroundStyle(Theme.ink).tint(Theme.accent)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .paperCard(Theme.Radius.chip)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 8)], alignment: .leading, spacing: 14) {
                    ForEach(vm.shapingSearchResults(query), id: \.self) { app in
                        PickTile(target: app, selected: isPicked(app)) { toggle(app) }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 210)

            HStack {
                Button("cancel", action: onClose).buttonStyle(ChipStyle())
                Spacer()
                CTAButton(existing == nil ? "add favourite" : "save") {
                    guard !trimmedName.isEmpty else { return }
                    let fav = Favourite(id: existing?.id ?? UUID(), glyph: glyph,
                                        name: trimmedName, intentText: trimmedName, targets: picks)
                    if existing == nil { vm.addFavourite(fav) } else { vm.updateFavourite(fav) }
                    onClose()
                }
                .opacity(trimmedName.isEmpty ? 0.5 : 1)
            }
        }
        .padding(Theme.Space.lg)
        .frame(width: 460)
        .background(Theme.bg)
    }

    private func isPicked(_ t: Target) -> Bool { TargetMatcher.matches(t, anyOf: picks) }
    private func toggle(_ t: Target) {
        if let i = picks.firstIndex(where: { TargetMatcher.matches($0, t) }) { picks.remove(at: i) }
        else { picks.append(t) }
    }
}

/// An icon tile in the favourite's app picker (iOS-home-screen style, like shaping).
struct PickTile: View {
    let target: Target
    let selected: Bool
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    AppIcon(target: target).frame(width: 50, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile)
                            .stroke(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), lineWidth: 2.5))
                        .opacity(selected ? 1 : 0.85)
                    if selected {
                        Text("✓").font(.system(size: 10, weight: .black, design: .rounded))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 18, height: 18).background(Theme.accent, in: Circle())
                            .offset(x: 6, y: -6)
                    }
                }
                Text(target.name).font(Theme.rounded(10, .medium)).foregroundStyle(Theme.muted)
                    .lineLimit(1).frame(maxWidth: 62)
            }
        }
        .buttonStyle(.plain).handCursor()
    }
}

// MARK: - Focus (+ taper when expired)

public struct FocusView: View {
    let intent: String
    let elapsedMin: Int
    let totalMin: Int?
    let expired: Bool
    let openFreely: [Target]
    let candidateApps: [Target]
    let candidateSites: [Target]
    var onDone: () -> Void
    var onBreak: () -> Void
    var onExtend: () -> Void
    var onAllow: (Target, Bool) -> Void
    var onDisallow: (Target) -> Void
    var onOpen: (Target) -> Void

    @State private var showAdd = false

    public init(intent: String, elapsedMin: Int, totalMin: Int?, expired: Bool,
                openFreely: [Target] = [], candidateApps: [Target] = [], candidateSites: [Target] = [],
                onDone: @escaping () -> Void, onBreak: @escaping () -> Void, onExtend: @escaping () -> Void,
                onAllow: @escaping (Target, Bool) -> Void = { _, _ in },
                onDisallow: @escaping (Target) -> Void = { _ in },
                onOpen: @escaping (Target) -> Void = { _ in }) {
        self.intent = intent; self.elapsedMin = elapsedMin; self.totalMin = totalMin; self.expired = expired
        self.openFreely = openFreely; self.candidateApps = candidateApps; self.candidateSites = candidateSites
        self.onDone = onDone; self.onBreak = onBreak; self.onExtend = onExtend
        self.onAllow = onAllow; self.onDisallow = onDisallow; self.onOpen = onOpen
    }

    public var body: some View {
        VStack(spacing: 20) {
            Text(expired ? "time's up 🌱" : "focusing on")
                .font(Theme.rounded(15, .semibold)).foregroundStyle(Theme.muted)
            Text(intent)
                .font(Theme.rounded(28, .bold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            ProgressRing(fraction: fraction, label: ringLabel).frame(width: 130, height: 130)

            HStack(spacing: 14) {
                CTAButton("i'm done ✓", action: onDone)
                if expired {
                    Button("5 more minutes", action: onExtend).buttonStyle(ChipStyle())
                } else {
                    Button("take 15", action: onBreak).buttonStyle(ChipStyle())
                }
            }

            if !openFreely.isEmpty { allowedSection }
        }
        .screen()
    }

    private var allowedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("open freely")
                    .font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.muted)
                Spacer()
                Button { showAdd = true } label: {
                    Text("+ allow something").font(Theme.rounded(12, .bold)).foregroundStyle(Theme.ink)
                }
                .buttonStyle(.plain).handCursor()
                .popover(isPresented: $showAdd, arrowEdge: .bottom) {
                    AddTargetPopover(apps: candidateApps, sites: candidateSites) { target, remember in
                        onAllow(target, remember); showAdd = false
                    }
                }
            }
            if !allowedApps.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 8)], alignment: .leading, spacing: 16) {
                    ForEach(allowedApps, id: \.self) { target in
                        AllowedAppTile(target: target, onOpen: { onOpen(target) }, onRemove: { onDisallow(target) })
                    }
                }
            }
            if !allowedSites.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(allowedSites, id: \.self) { target in
                        AllowedChip(target: target, onOpen: { onOpen(target) }) { onDisallow(target) }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 540)
        .paperCard()
    }

    private var allowedApps: [Target] { openFreely.filter { $0.type == .app } }
    private var allowedSites: [Target] { openFreely.filter { $0.type == .site } }

    // Time LEFT — the ring starts full and drains as the session burns down.
    private var fraction: Double {
        guard let t = totalMin, t > 0 else { return 1 }
        return max(0, 1 - Double(elapsedMin) / Double(t))
    }
    private var ringLabel: String {
        totalMin != nil ? "\(elapsedMin)/\(totalMin!)m" : "\(elapsedMin)m"
    }
}

/// An in-lane app on the Focus screen, iOS-home-screen style (same look as the
/// shaping grid): tap the icon to open it now, the × badge to drop it from the lane.
struct AllowedAppTile: View {
    let target: Target
    var onOpen: () -> Void
    var onRemove: () -> Void
    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    AppIcon(target: target)
                        .frame(width: 54, height: 54)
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
                    .help("remove from lane")
                }
                Text(target.name)
                    .font(Theme.rounded(10, .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).frame(maxWidth: 64)
            }
        }
        .buttonStyle(.plain).handCursor()
        .help("open \(target.name)")
    }
}

struct AllowedChip: View {
    let target: Target
    var onOpen: () -> Void = {}
    var onRemove: () -> Void
    var body: some View {
        HStack(spacing: 5) {
            // Tapping the icon+name launches the target; the × stays a separate hit area.
            Button(action: onOpen) {
                HStack(spacing: 5) {
                    // Apps always carry their real icon (never a glyph stand-in — ADR-0005).
                    if target.type == .app {
                        AppIcon(target: target).frame(width: 16, height: 16)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        Text("🌐").font(.system(size: 11))
                    }
                    Text(target.name).font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                }
            }
            .buttonStyle(.plain).handCursor()
            Button(action: onRemove) {
                Text("×").font(Theme.rounded(13, .bold)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).handCursor()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .paperPill()
        .help("open \(target.name)")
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
    var onContinue: () -> Void

    public init(minutes: Int, intent: String, detours: Int, reclaimedHours: Int, onContinue: @escaping () -> Void) {
        self.minutes = minutes; self.intent = intent; self.detours = detours
        self.reclaimedHours = reclaimedHours; self.onContinue = onContinue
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
    var onOpen: () -> Void
    public init(vm: SessionViewModel, onOpen: @escaping () -> Void) { self.vm = vm; self.onOpen = onOpen }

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
                }
                .padding(.top, 2)
            case .onBreak:
                Text("on a break 🎟️").font(Theme.rounded(16, .bold))
                Text(vm.breakRemainingLabel).font(Theme.rounded(13, .regular)).foregroundStyle(.secondary)
                Button("i'm back") { vm.endBreakNow() }
            case .idle:
                Text("no intent yet").font(Theme.rounded(16, .bold))
                Text("name what you're here to do").font(Theme.rounded(12, .regular)).foregroundStyle(.secondary)
                Button("open intentful", action: onOpen).padding(.top, 2)
            }

            Divider()
            Button("⚙ settings") { vm.showingSettings = true; onOpen() }
                .font(Theme.rounded(12, .regular))
            Button("🛠 capability debug") { vm.showingDebug = true; onOpen() }
                .font(Theme.rounded(12, .regular))
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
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
            } else if let done = vm.justFinished {
                DoneView(minutes: done.focusedMinutes, intent: done.intentSummary,
                         detours: done.detours, reclaimedHours: vm.consistency.reclaimedThisWeekMinutes / 60,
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
                              candidateApps: vm.installedApps,
                              candidateSites: vm.commonSites,
                              onDone: vm.done, onBreak: vm.takeBreak, onExtend: vm.extend,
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
