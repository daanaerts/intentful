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
                Text("graceful quit only — each app can still prompt to save (never a force-quit). open browser tabs that aren’t in your sites stay put; they’ll just wait behind a gentle pause.")
                    .font(Theme.rounded(11.5)).foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center).frame(maxWidth: 440)
                Button("leave them open, start anyway →") { confirmSkip = true }
                    .buttonStyle(.plain).handCursor()
                    .font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: 560)
        .screen()
        .alert("Start anyway?", isPresented: $confirmSkip) {
            Button("Start anyway", role: .destructive) { vm.dismissClear() }
            Button("Keep closing", role: .cancel) {}
        } message: {
            Text("\(vm.clearList.count) apps are still open and aren’t part of this. They’ll wait behind a gentle pause if you reach for them.")
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
            ForEach(vm.clearList) { app in
                HStack(spacing: 10) {
                    AppIcon(target: .app(bundleID: app.bundleID ?? "", name: app.name))
                        .frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(app.name).font(Theme.rounded(13, .semibold))
                        .foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    // The "make it stick" affordance — the founder's ⋯. Quiet by default;
                    // "Close" stays the loud 90% action. A standing rule born in flow, so
                    // this app is handled its own way every session from now on.
                    Menu {
                        Button { vm.promoteClearApp(app, to: .allow) } label: {
                            Label("always allow · an essential", systemImage: "checkmark.circle")
                        }
                        Button { vm.promoteClearApp(app, to: .suspend) } label: {
                            Label("always suspend · hide when I focus", systemImage: "moon.zzz")
                        }
                        Button { vm.promoteClearApp(app, to: .block) } label: {
                            Label("always slow it down · a rabbit-hole", systemImage: "tortoise")
                        }
                    } label: {
                        Text("⋯").font(Theme.rounded(14, .bold)).foregroundStyle(Theme.muted)
                            .frame(width: 30, height: 28).paperPill()
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .frame(width: 38).handCursor()
                    .help("Make a standing rule for \(app.name)")
                    Button { vm.closeClearApp(pid: app.id) } label: {
                        Text("close").font(Theme.rounded(12, .bold)).foregroundStyle(Theme.ink)
                            .fixedSize()
                            .padding(.horizontal, 12).padding(.vertical, 6).paperPill()
                    }
                    .buttonStyle(.plain).handCursor()
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .paperCard(Theme.Radius.card)
            }
        }
        .frame(maxWidth: 540)
    }
}
