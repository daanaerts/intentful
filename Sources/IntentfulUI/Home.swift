import SwiftUI
import AppKit
import IntentfulCore

// MARK: - Home — the command field ("what are you here to do?")
//
// Home is no longer a menu that entices you to do something — it's a command field
// that asks you to declare an intent, you type, you press ↵. The session assembles
// itself under the field as you type (show-don't-tell, ADR-0011) and starts on
// Return (keyboard-first, ADR-0014). Favourites & history survive only as recall +
// learning, never as a browsable shelf (supersedes ADR-0009). Visual language is
// "paper + command field" (ADR-0013); the source of truth is `theme-a-home.html`.

/// Volatile Home UI state, held in a reference type so the long-lived `NSEvent`
/// monitors (hold-⌘ reveal + keyboard navigation) read and write live values rather
/// than a stale captured `@State` snapshot.
@MainActor final class HomeKeys: ObservableObject {
    /// ⌘ is held → reveal the key badges on each affordance (ADR-0014).
    @Published var showKeys = false
    /// The main command field currently holds focus (gates the keyboard handlers).
    @Published var fieldFocused = false

    // The duration popover (⌘D) and omni-add popover (⌘K).
    @Published var showDuration = false
    @Published var showOmni = false
    @Published var omniQuery = ""
    @Published var omniHighlight = 0

    // The recall autocomplete (typing, ⌘R, or ↓ in an empty field).
    @Published var showRecall = false
    @Published var recall: [RecallItem] = []
    @Published var recallHighlight = -1

    /// Set while a recall selection is programmatically setting the draft, so the
    /// draft's `onChange` doesn't treat it as fresh typing (which would re-derive the
    /// lane over the restored one and re-open the dropdown). Not @Published — no view
    /// observes it; only the key monitor + handlers read it. Consumed in `onDraftChange`.
    var recalling = false
}

/// The whole Home screen: top bar · centered command field + assembled lane · corner
/// affordances · the ⌘/ cheat sheet. Snapshot-renderable (no live ScrollView).
public struct GateView: View {
    @ObservedObject var vm: SessionViewModel
    @StateObject private var keys = HomeKeys()
    @State private var flagMonitor: Any?
    @State private var keyMonitor: Any?
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            VStack(spacing: 0) {
                HomeTopBar(vm: vm, keys: keys)
                HomeContent(vm: vm, keys: keys)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .bottomLeading) { debugCorner }
        .overlay(alignment: .bottom) { kbdHint }
        .overlay(alignment: .bottomTrailing) { jailCorner }
        .overlay { if vm.showCheatSheet { CheatSheetOverlay(vm: vm) } }
        .onAppear { installMonitors() }
        .onDisappear { removeMonitors() }
    }

    // ── corner affordances (plain, in the window corners — NO frame/pill) ──

    // The key badge floats ABOVE the corner as an overlay (not a VStack sibling), so
    // revealing it on hold-⌘ never resizes the corner or nudges the layout.
    private var debugCorner: some View {
        Button { vm.showingDebug = true } label: {
            Text("debug").font(Theme.ui2(13, .semibold)).foregroundStyle(Theme.muted)
                .overlay(alignment: .top) {
                    if keys.showKeys { KeyBadge("⌘⇧D").offset(y: -22) }
                }
        }
        .buttonStyle(.plain).handCursor()
        .padding(.horizontal, 30).padding(.vertical, 26)
    }

    private var jailCorner: some View {
        Button { vm.takeBreak() } label: {
            HStack(spacing: 8) {
                Image(systemName: "ticket").font(.system(size: 14, weight: .regular))
                Text("get out of jail free").font(Theme.ui2(13, .semibold))
            }
            .foregroundStyle(Theme.muted)
            .overlay(alignment: .top) {
                if keys.showKeys { KeyBadge("⌘J").offset(y: -22) }
            }
        }
        .buttonStyle(.plain).handCursor()
        .padding(.horizontal, 30).padding(.vertical, 26)
    }

    /// The persistent, faint hint that teaches the hold-⌘ trick; lights up while held.
    private var kbdHint: some View {
        HStack(spacing: 7) {
            Kbd("⌘", highlighted: keys.showKeys)
            Text("shortcuts").font(Theme.mono(11))
                .foregroundStyle(keys.showKeys ? Theme.accent : Theme.faint)
        }
        .padding(.vertical, 26)
        .animation(Theme.Motion.soft(), value: keys.showKeys)
    }

    // ── keyboard layer (ADR-0014): hold-⌘ reveal + field navigation ──

    private func installMonitors() {
        let vm = vm, keys = keys
        // Extract the Sendable bits (a Bool / a key code) BEFORE the main-actor hop so
        // the non-Sendable NSEvent never crosses the isolation boundary. The monitors
        // fire on the main thread already; `assumeIsolated` just records that.
        flagMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let commandDown = event.modifierFlags.contains(.command)
            MainActor.assumeIsolated { keys.showKeys = commandDown }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = event.keyCode
            let handled = MainActor.assumeIsolated { homeHandleKeyDown(code, vm: vm, keys: keys) }
            return handled ? nil : event   // swallow what we handled; pass typing through
        }
    }
    private func removeMonitors() {
        if let m = flagMonitor { NSEvent.removeMonitor(m) }
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        flagMonitor = nil; keyMonitor = nil
    }
}

/// The keyboard brain. Runs on the main thread (event monitors fire there) and only
/// ever touches reference types (`vm`, `keys`), so it always sees live state. Returns
/// `true` when it handled the key (the caller swallows it), `false` to pass it
/// through (so normal typing still reaches the focused field).
@MainActor
private func homeHandleKeyDown(_ keyCode: UInt16, vm: SessionViewModel, keys: HomeKeys) -> Bool {
    let kReturn: UInt16 = 36, kEnter: UInt16 = 76, kEsc: UInt16 = 53
    let kDown: UInt16 = 125, kUp: UInt16 = 126

    // The cheat sheet eats Esc, passes everything else.
    if vm.showCheatSheet {
        if keyCode == kEsc { vm.showCheatSheet = false; return true }
        return false
    }

    // The omni-add popover owns the keys while open (its own field is focused).
    if keys.showOmni {
        let results = vm.omniResults(keys.omniQuery)
        switch keyCode {
        case kDown: keys.omniHighlight = min(keys.omniHighlight + 1, max(results.count - 1, 0)); return true
        case kUp:   keys.omniHighlight = max(keys.omniHighlight - 1, 0); return true
        case kReturn, kEnter:
            if results.indices.contains(keys.omniHighlight) {
                let t = results[keys.omniHighlight]
                if t.type == .app { vm.addInlineApp(t) } else { vm.addInlineSite(t) }
            } else if !keys.omniQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                vm.addInlineSite(host: keys.omniQuery)   // "press ↵ to add as a site"
            }
            closeOmni(keys); return true
        case kEsc: closeOmni(keys); return true
        default: return false   // typing into the omni field
        }
    }

    guard keys.fieldFocused else { return false }
    switch keyCode {
    case kReturn, kEnter:                    // the act: accept a recalled intent, else start
        if keys.showRecall, keys.recall.indices.contains(keys.recallHighlight) {
            keys.recalling = true
            vm.recall(keys.recall[keys.recallHighlight])
            keys.showRecall = false; keys.recall = []; keys.recallHighlight = -1
            return true
        }
        if !vm.draft.trimmingCharacters(in: .whitespaces).isEmpty {
            keys.showRecall = false; vm.startInline()
        }
        return true
    case kDown:                              // ↓ opens / moves the recall list
        if !keys.showRecall {
            keys.recall = vm.recallItems(vm.draft)
            guard !keys.recall.isEmpty else { return true }
            keys.showRecall = true; keys.recallHighlight = 0; return true
        }
        keys.recallHighlight = min(keys.recallHighlight + 1, keys.recall.count - 1); return true
    case kUp:
        if keys.showRecall { keys.recallHighlight = max(keys.recallHighlight - 1, 0) }
        return true
    case kEsc:                               // dismiss transient UI (mockup: never clears text)
        if keys.showRecall { keys.showRecall = false; keys.recallHighlight = -1; return true }
        if keys.showDuration { keys.showDuration = false; return true }
        return false
    default: return false
    }
}

@MainActor private func closeOmni(_ keys: HomeKeys) {
    keys.showOmni = false; keys.omniQuery = ""; keys.omniHighlight = 0
}

/// The centered hero: the command field + the lane that assembles under it. The
/// chips ARE the shaping — no narration, no card box (ADR-0011, ADR-0013).
struct HomeContent: View {
    @ObservedObject var vm: SessionViewModel
    @ObservedObject var keys: HomeKeys
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                fieldBar
                if vm.inlineLane != nil {
                    assembledLane.padding(.top, 20)
                }
            }
            .frame(maxWidth: 600)
            .overlay(alignment: .top) {
                if keys.showRecall && !keys.recall.isEmpty {
                    RecallDropdown(items: keys.recall, highlight: keys.recallHighlight, onPick: pick)
                        .offset(y: 82)   // the 74px field + an 8px gap
                        .zIndex(20)
                }
            }
            .animation(reduceMotion ? nil : Theme.Motion.calm(), value: vm.inlineLane != nil)
            Spacer(minLength: 0)
            Spacer(minLength: 0)         // bottom-weight a touch, like the mockup
        }
        .padding(.horizontal, 30)
        .onChange(of: vm.draft) { onDraftChange() }
        .onChange(of: vm.pendingHomeCommand) { handleCommand() }
        .onChange(of: fieldFocused) { keys.fieldFocused = fieldFocused }
        // A popover takes key window, so the field loses focus while it's up; restore
        // focus on close so the keyboard layer (↵/↑/↓/Esc) keeps working. Also reset
        // the omni query so the next open starts fresh (covers outside-click dismiss).
        .onChange(of: keys.showOmni) {
            if !keys.showOmni { fieldFocused = true; keys.omniQuery = ""; keys.omniHighlight = 0 }
        }
        .onChange(of: keys.showDuration) { if !keys.showDuration { fieldFocused = true } }
        .onAppear { vm.pendingHomeCommand = nil; fieldFocused = true; keys.fieldFocused = true }
    }

    // ── the command field (the hero) ──

    private var fieldBar: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
        return HStack(spacing: 16) {
            TextField("", text: $vm.draft,
                      prompt: Text("what are you here to do?").foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(Theme.ui2(24, .medium))
                .foregroundStyle(Theme.ink).tint(Theme.accent)
                .focused($fieldFocused)
            startAffordance
        }
        .padding(.horizontal, 22)
        .frame(height: 74)
        .background(Theme.card, in: shape)
        .overlay(shape.stroke(fieldFocused ? Theme.accent : Theme.line2, lineWidth: fieldFocused ? 1.5 : 1))
        // The accent-soft focus halo (ADR-0013: a neutral soft shadow lifts the field;
        // the accent ring is the one place a colored outline is allowed, on focus).
        .overlay {
            if fieldFocused {
                shape.stroke(Theme.accentSoft, lineWidth: 3).padding(-2)
            }
        }
        // The one allowed soft lift (ADR-0013): the mockup's two-layer neutral shadow.
        .shadow(color: Theme.ink.opacity(0.12), radius: 26, y: 14)
        .shadow(color: Theme.ink.opacity(0.06), radius: 4, y: 2)
        .animation(Theme.Motion.soft(), value: fieldFocused)
        .contentShape(shape)
        .onTapGesture { fieldFocused = true }
    }

    /// The `start ↵` affordance — lit once a lane exists; click (or ↵) starts.
    private var startAffordance: some View {
        Button { keys.showRecall = false; vm.startInline() } label: {
            HStack(spacing: 8) {
                Text("start").font(Theme.ui2(13.5, .semibold))
                Kbd("↵")
            }
            .foregroundStyle(Theme.accent)
            .opacity(vm.inlineLane != nil ? 1 : 0.28)
        }
        .buttonStyle(.plain).handCursor()
        .disabled(vm.inlineLane == nil)
        .animation(Theme.Motion.soft(), value: vm.inlineLane != nil)
    }

    // ── the assembling lane (no card box — the chips ARE the shaping) ──

    private var assembledLane: some View {
        InlineFlow(spacing: 9, lineSpacing: 9) {
            durationChip
            ForEach(vm.inlineApps, id: \.self) { app in
                InlineToolChip(target: app) { vm.removeInlineApp(app) }
            }
            ForEach(vm.inlineSites, id: \.self) { site in
                InlineToolChip(target: site) { vm.removeInlineSite(site) }
            }
            addButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 2)
    }

    private var durationChip: some View {
        Button { keys.showDuration = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "clock").font(.system(size: 11, weight: .bold))   // reads as a *time* choice (esp. "open-ended")
                Text(vm.inlineDurationLabel).font(Theme.mono(12.5, .bold))
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.plain).handCursor().help("change duration · ⌘D")
        .overlay(alignment: .bottom) { if keys.showKeys { KeyBadge("⌘D").offset(y: 22) } }
        .popover(isPresented: $keys.showDuration, arrowEdge: .bottom) {
            DurationPopover(vm: vm) { keys.showDuration = false }
        }
    }

    private var addButton: some View {
        Button { keys.showOmni = true } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.muted)
                .frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(Theme.line2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).handCursor().help("add an app or site · ⌘K")
        .overlay(alignment: .bottom) { if keys.showKeys { KeyBadge("⌘K").offset(y: 22) } }
        .popover(isPresented: $keys.showOmni, arrowEdge: .bottom) {
            OmniAddPopover(vm: vm, keys: keys)
        }
    }

    // ── handlers ──

    private func onDraftChange() {
        // A recall selection set the draft and already built+pinned the lane — don't
        // re-derive over it or re-open the dropdown (the `t != q` filter would keep
        // substring siblings). Consume the flag and bail.
        if keys.recalling { keys.recalling = false; return }
        vm.refreshInline()
        keys.recall = vm.recallItems(vm.draft)
        keys.showRecall = !keys.recall.isEmpty && !vm.draft.trimmingCharacters(in: .whitespaces).isEmpty
        keys.recallHighlight = -1
    }

    private func handleCommand() {
        guard let cmd = vm.pendingHomeCommand else { return }
        vm.pendingHomeCommand = nil
        switch cmd {
        // Duration / omni-add are anchored to the assembled lane — only meaningful once
        // a lane exists (else the popover has no anchor and the state gets stuck).
        case .duration: if vm.inlineLane != nil { keys.showDuration = true }
        case .omniAdd:  if vm.inlineLane != nil { keys.showOmni = true }
        case .recall:
            keys.recall = vm.recallItems("")
            keys.showRecall = !keys.recall.isEmpty
            keys.recallHighlight = keys.recall.isEmpty ? -1 : 0
        }
    }

    private func pick(_ item: RecallItem) {
        keys.recalling = true
        vm.recall(item)
        keys.showRecall = false; keys.recall = []; keys.recallHighlight = -1
        fieldFocused = true
    }
}

// MARK: - Home pieces

/// The top bar: breathing wordmark (ringless `BrandMark`) + the settings gear.
struct HomeTopBar: View {
    @ObservedObject var vm: SessionViewModel
    @ObservedObject var keys: HomeKeys
    @State private var gearHover = false

    var body: some View {
        HStack {
            HStack(spacing: 10) {
                BrandMark(size: 20)
                Text("intentful").font(Theme.ui2(15, .semibold)).foregroundStyle(Theme.ink)
            }
            Spacer()
            // End-of-day resurface seam (MCP-GATE Phase 2): a quiet count, shown only
            // when there are ideas to return to. Opens the review/triage screen.
            if vm.openKeptCount > 0 {
                Button { vm.reviewKept() } label: {
                    Text("\(vm.openKeptCount) kept")
                        .font(Theme.mono(12.5, .semibold)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain).handCursor().help("what you kept").padding(.trailing, 6)
            }
            Button { vm.showingSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(gearHover ? Theme.ink : Theme.muted)
                    .padding(6)
                    // The key badge is an overlay (the mockup's absolutely-positioned
                    // ::after) so revealing it on hold-⌘ never changes the layout.
                    .overlay(alignment: .bottom) {
                        if keys.showKeys { KeyBadge("⌘,").offset(y: 22) }
                    }
            }
            .buttonStyle(.plain).handCursor().help("settings · ⌘,")
            .onHover { gearHover = $0 }
        }
        .padding(.horizontal, 26).padding(.vertical, 22)
    }
}

/// A pick in the assembled lane: its real app icon (ADR-0005) or a site globe-well +
/// domain, with a hover-revealed remove. Matches `theme-a-home.html` (.tile / .site).
struct InlineToolChip: View {
    let target: Target
    var onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            tile
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.card)
                    .frame(width: 17, height: 17)
                    .background(Theme.ink2, in: Circle())
            }
            .buttonStyle(.plain).handCursor()
            .opacity(hovering ? 1 : 0)
            .offset(x: 6, y: -6)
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
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                    .frame(width: 22, height: 22)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(target.name).font(Theme.ui2(12.5, .semibold)).foregroundStyle(Theme.ink2)
            }
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
            .cardSurface(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
    }
}

/// The omni-add popover (⌘K / the ＋): one little command field with a **unified**
/// type-ahead over installed apps (real icons) AND common sites (globe). ↑↓/↵ are
/// driven by the Home key monitor; click adds; Esc cancels. The ONLY add path.
struct OmniAddPopover: View {
    @ObservedObject var vm: SessionViewModel
    @ObservedObject var keys: HomeKeys
    @FocusState private var focused: Bool

    var body: some View {
        let results = vm.omniResults(keys.omniQuery)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
                TextField("", text: $keys.omniQuery,
                          prompt: Text("add an app or site…").foregroundStyle(Theme.faint))
                    .textFieldStyle(.plain)
                    .font(Theme.ui2(13, .semibold)).foregroundStyle(Theme.ink).tint(Theme.accent)
                    .focused($focused)
            }
            .padding(.horizontal, 11).padding(.vertical, 10)

            Divider().overlay(Theme.line)

            if results.isEmpty {
                Text(keys.omniQuery.trimmingCharacters(in: .whitespaces).isEmpty
                     ? "type a name — apps & sites both live here"
                     : "no match — press ↵ to add “\(keys.omniQuery)” as a site")
                    .font(Theme.ui2(12.5)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 11).padding(.vertical, 10)
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element) { idx, target in
                        OmniRow(target: target, highlighted: idx == keys.omniHighlight) { add(target) }
                    }
                }
                .padding(5)
            }
        }
        .frame(width: 250)
        .onAppear { keys.omniHighlight = 0; focused = true }
    }

    private func add(_ t: Target) {
        if t.type == .app { vm.addInlineApp(t) } else { vm.addInlineSite(t) }
        closeOmni(keys)
    }
}

struct OmniRow: View {
    let target: Target
    let highlighted: Bool
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                if target.type == .app {
                    AppIcon(target: target).frame(width: 22, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "globe").font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        .frame(width: 22, height: 22)
                        .background(Theme.tile, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Text(target.name).font(Theme.ui2(13, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                Text(target.type == .app ? "app" : "site")
                    .font(Theme.mono(10, .medium)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(highlighted ? Theme.accentSoft : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// The duration popover (⌘D / the chip): the same presets the shaping rail had —
/// 5 · 15 · 30 · custom. Sets `durationChoice`; the chip reflects the new value.
struct DurationPopover: View {
    @ObservedObject var vm: SessionViewModel
    var onClose: () -> Void
    @State private var custom = ""
    private let presets = [5, 15, 30]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(presets, id: \.self) { m in
                Button { vm.durationChoice = .minutes(m); onClose() } label: {
                    HStack(spacing: 6) {
                        Text("\(m)").font(Theme.mono(13, .semibold))
                        Text("min").font(Theme.ui2(13, .semibold))
                        Spacer(minLength: 14)
                        if vm.inlineDurationMinutes == m {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .foregroundStyle(vm.inlineDurationMinutes == m ? Theme.accent : Theme.ink)
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .frame(width: 138, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).handCursor()
            }
            Divider().overlay(Theme.line).padding(.vertical, 3)
            HStack(spacing: 7) {
                TextField("", text: $custom,
                          prompt: Text("\(vm.inlineDurationMinutes ?? 25)").foregroundStyle(Theme.faint))
                    .textFieldStyle(.plain).font(Theme.mono(12.5)).frame(width: 50)
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.line2))
                    .onSubmit {
                        if let v = Int(custom), v > 0 { vm.durationChoice = .minutes(v); onClose() }
                    }
                Text("min").font(Theme.mono(12)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 11).padding(.top, 3).padding(.bottom, 1)
        }
        .padding(5)
        .frame(width: 158)
    }
}

/// History as quiet autocomplete under the field — recall, not a browsable shelf.
/// A saved favourite shows the "saved" marker; selecting one restores its exact lane.
struct RecallDropdown: View {
    let items: [RecallItem]
    let highlight: Int
    var onPick: (RecallItem) -> Void

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                Button { onPick(item) } label: {
                    HStack(spacing: 11) {
                        Text(item.text).font(Theme.ui2(15, .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        if item.saved {
                            Text("saved").font(Theme.mono(9.5, .bold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Theme.accent))
                        } else if item.kept {
                            Text("kept").font(Theme.mono(9.5, .bold)).foregroundStyle(Theme.muted)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Theme.muted.opacity(0.5)))
                        }
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(idx == highlight ? Theme.accentSoft : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).handCursor()
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line2))
        .shadow(color: Theme.ink.opacity(0.16), radius: 30, y: 16)
    }
}

/// The ⌘/ cheat sheet — the full binding map (ADR-0014), dismiss on tap or Esc.
struct CheatSheetOverlay: View {
    @ObservedObject var vm: SessionViewModel
    private let rows: [(String, String)] = [
        ("type", "name what you're here to do"),
        ("↵", "start intentful session"),
        ("esc", "dismiss"),
        ("⌘D", "duration"),
        ("⌘K", "add an app or site"),
        ("⌘R", "recall a recent intent"),
        ("⌘J", "get out of jail free"),
        ("⌘,", "settings"),
        ("⌘⇧D", "debug"),
        ("⌘/", "this cheat sheet"),
    ]
    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
                .onTapGesture { vm.showCheatSheet = false }
            VStack(alignment: .leading, spacing: 11) {
                Text("keyboard").font(Theme.ui2(13, .bold)).foregroundStyle(Theme.muted)
                ForEach(rows, id: \.0) { row in
                    HStack(spacing: 14) {
                        Text(row.0).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.ink2)
                            .frame(width: 48, alignment: .leading)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.line2))
                        Text(row.1).font(Theme.ui2(13.5, .medium)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                    }
                }
            }
            .padding(24).frame(width: 360)
            .paperCard(Theme.Radius.panel)
            .shadow(color: Theme.ink.opacity(0.18), radius: 30, y: 16)
        }
    }
}

/// A monospaced key-hint badge revealed while ⌘ is held (the hold-⌘ reveal, ADR-0014).
struct KeyBadge: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(Theme.mono(10.5, .semibold)).foregroundStyle(Theme.ink2)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.line2))
            .shadow(color: Theme.ink.opacity(0.12), radius: 4, y: 2)
            .fixedSize()
            .transition(.opacity)
    }
}

/// A small inline keycap (the field's `start ↵`, the ⌘ hint).
struct Kbd: View {
    let text: String
    var highlighted: Bool
    init(_ text: String, highlighted: Bool = false) { self.text = text; self.highlighted = highlighted }
    var body: some View {
        Text(text).font(Theme.mono(12, .medium))
            .foregroundStyle(highlighted ? Theme.accent : Theme.muted)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(highlighted ? Theme.accent : Theme.line2))
    }
}

// MARK: - A minimal flow layout (left-to-right, wraps when the row is full).
// Used by the assembled lane so the duration + app tiles + site chips + ＋ reflow.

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
