import SwiftUI
import IntentfulCore

/// Screen shown right after "Start" when off-lane apps are open and the user's
/// "when you start" setting is **Ask**. Graceful quit only — never a force-quit,
/// and always skippable (with a confirm) so it stays a help, not a wall.
public struct ClearSpaceView: View {
    @ObservedObject var vm: SessionViewModel
    @State private var confirmSkip = false
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(spacing: 16) {
            Orb(size: 64)
            Text("let’s clear your space")
                .font(Theme.rounded(28, .bold)).foregroundStyle(Theme.ink)
            Text(vm.clearList.isEmpty
                 ? "nothing in the way. you’re ready."
                 : "a few open apps aren’t part of this — close them so nothing pulls you away.")
                .font(Theme.rounded(14)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)

            if vm.clearList.isEmpty {
                CTAButton("start focusing →") { vm.dismissClear() }.padding(.top, 4)
            } else {
                CTAButton("close all \(vm.clearList.count) now") { vm.closeAllClear() }
                grid
                Text("graceful quit only — each app can still prompt to save (never a force-quit). one with unsaved changes stays open so you can decide. open browser tabs that aren’t in your sites stay put; they’ll just wait behind one breath.")
                    .font(Theme.rounded(11.5)).foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center).frame(maxWidth: 440)
                Button("leave them open, start anyway →") { confirmSkip = true }
                    .buttonStyle(.plain).handCursor()
                    .font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: 560)
        .screen()
        .overlay(alignment: .topLeading) {
            Button { vm.changeIntent() } label: {
                Text("← change intent")
                    .font(Theme.rounded(13.5, .semibold)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 13).padding(.vertical, 8)
            }
            .buttonStyle(.plain).handCursor().backShortcut("Change intent")
            .padding(Theme.Space.xxl)
        }
        .alert("Start anyway?", isPresented: $confirmSkip) {
            Button("Start anyway", role: .destructive) { vm.dismissClear() }
            Button("Keep closing", role: .cancel) {}
        } message: {
            Text("\(vm.clearList.count) apps are still open and aren’t part of this. They’ll wait behind one breath if you reach for them.")
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
            ForEach(vm.clearList) { app in ClearAppRow(vm: vm, app: app) }
        }
        .frame(maxWidth: 540)
    }
}

/// One clear-list row, honest about the close lifecycle (we never assume a graceful quit
/// worked): plain → `closing…` (a spinner while we confirm it terminated) → if it lingers,
/// `still open` (it's holding a save dialog) with a calm accent border + a "try again".
private struct ClearAppRow: View {
    @ObservedObject var vm: SessionViewModel
    let app: RunningAppInfo

    private var closing: Bool { vm.clearClosing.contains(app.id) }
    private var stuck: Bool { vm.clearStuck.contains(app.id) }

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(target: .app(bundleID: app.bundleID ?? "", name: app.name))
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .opacity(closing ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(Theme.rounded(13, .semibold))
                    .foregroundStyle(Theme.ink).lineLimit(1)
                if stuck {
                    Text("still open — it may be asking you to save")
                        .font(Theme.rounded(10.5)).foregroundStyle(Theme.muted).lineLimit(2)
                } else if closing {
                    Text("closing…").font(Theme.rounded(10.5)).foregroundStyle(Theme.faint)
                }
            }
            Spacer(minLength: 8)
            if closing {
                // in flight — no actions; the terminate observer (or the grace-window confirm)
                // resolves it to gone-or-stuck. We don't pretend it's closed.
                ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 30)
            } else {
                // The "keep it" affordance — the founder's ⋯. "add to this session" keeps it open
                // just for now; "always allow" makes it a standing essential.
                Menu {
                    Button { vm.addClearAppToSession(app) } label: {
                        Label("add to this session", systemImage: "plus.circle")
                    }
                    Button { vm.promoteClearApp(app, to: .allow) } label: {
                        Label("always allow · an essential", systemImage: "checkmark.circle")
                    }
                } label: {
                    Text("⋯").font(Theme.rounded(14, .bold)).foregroundStyle(Theme.muted)
                        .frame(width: 30, height: 28).paperPill()
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: 38).handCursor()
                .help("Keep \(app.name) — just this session, or always")
                Button { vm.closeClearApp(pid: app.id) } label: {
                    Text(stuck ? "try again" : "close").font(Theme.rounded(12, .bold)).foregroundStyle(Theme.ink)
                        .fixedSize()
                        .padding(.horizontal, 12).padding(.vertical, 6).paperPill()
                }
                .buttonStyle(.plain).handCursor()
                .help(stuck ? "bring \(app.name) forward so you can save, then it closes" : "close \(app.name)")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .paperCard(Theme.Radius.card, border: stuck ? Theme.accent.opacity(0.5) : Theme.line2)
    }
}
