import SwiftUI
import IntentfulCore

// The kept-ideas review (MCP-GATE Phase 2) — the resurface + triage seam. Paper
// register (ADR-0013). This is the humane half: an idea you caught mid-session comes
// back here so you can give it a home or let it go — capture that pairs with real
// retrieval (brain_fry §5). Voice: never "free your mind" (Zeigarnik, debunked); the
// trust is built by return, and "let it go" is shame-free (never "delete/discard").

public struct KeptReviewView: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("← done") { vm.showingKeptReview = false }
                    .buttonStyle(GhostButtonStyle()).backShortcut("Back")
                Spacer()
            }
            .padding(.bottom, 20)

            VStack(spacing: 6) {
                Text("what you kept").font(Theme.rounded(24, .semibold)).foregroundStyle(Theme.ink)
                Text("give each one a home, or let it go.")
                    .font(Theme.rounded(14, .medium)).foregroundStyle(Theme.muted)
            }
            .padding(.bottom, 22)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(vm.openKeptIdeas()) { idea in
                        KeptRow(idea: idea,
                                onDo:       { vm.doKeptNow(idea) },
                                onSchedule: { vm.scheduleKept(idea) },
                                onLetGo:    { vm.letGoKept(idea) },
                                onFocus:    { vm.makeKeptTodaysFocus(idea) })
                    }
                    if vm.openKeptIdeas().isEmpty {
                        Text("nothing kept right now.")
                            .font(Theme.rounded(14, .medium)).foregroundStyle(Theme.muted)
                            .padding(.top, 40)
                    }
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
        }
        .screen()
    }
}

/// One kept idea, as a paper-register card: the idea · where it was kept from · when,
/// an optional "show what you typed" disclosure for the verbatim prompt, and the four
/// triage acts. Public so the snapshot harness can compose rows directly.
public struct KeptRow: View {
    let idea: KeptIdea
    var onDo: () -> Void
    var onSchedule: () -> Void
    var onLetGo: () -> Void
    var onFocus: () -> Void
    @State private var showPrompt = false

    public init(idea: KeptIdea, onDo: @escaping () -> Void, onSchedule: @escaping () -> Void,
                onLetGo: @escaping () -> Void, onFocus: @escaping () -> Void) {
        self.idea = idea; self.onDo = onDo; self.onSchedule = onSchedule
        self.onLetGo = onLetGo; self.onFocus = onFocus
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(idea.summary).font(Theme.ui2(15, .semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !idea.keptFromIntent.isEmpty {
                        Text("from “\(idea.keptFromIntent)”")
                            .font(Theme.ui2(11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(idea.capturedAt.formatted(date: .omitted, time: .shortened))
                    .font(Theme.mono(11, .medium)).foregroundStyle(Theme.faint)
            }

            if !idea.capturedPrompt.isEmpty {
                Button { showPrompt.toggle() } label: {
                    Text(showPrompt ? "hide" : "show what you typed")
                        .font(Theme.ui2(11.5, .semibold)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain).handCursor()
                if showPrompt {
                    Text(idea.capturedPrompt)
                        .font(Theme.ui2(12.5)).foregroundStyle(Theme.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
                }
            }

            HStack(spacing: 8) {
                KeptActionButton(title: "do it now", action: onDo)
                KeptActionButton(title: "give it a time →", action: onSchedule)
                KeptActionButton(title: "make it today's focus", action: onFocus)
                Spacer(minLength: 8)
                KeptActionButton(title: "let it go", subtle: true, action: onLetGo)
            }
        }
        .padding(14)
        .paperCard()
    }
}

/// A small ghost pill for the triage acts — quieter than `GhostButtonStyle` (four sit
/// in a row). `subtle` is for "let it go": present and shame-free, never loud.
struct KeptActionButton: View {
    let title: String
    var subtle = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui2(12, .semibold))
                .foregroundStyle(subtle ? Theme.muted : Theme.ink2)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(Theme.card, in: Capsule())
                .overlay(Capsule().stroke(Theme.line2))
        }
        .buttonStyle(.plain).handCursor()
    }
}
