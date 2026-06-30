import SwiftUI
import AppKit
import IntentfulCore

/// A capability test bench, reachable from the 🛠 debug button. It lists the apps
/// actually running right now and lets you GRACEFULLY quit them — one by one, or
/// all but intentful. Graceful only (like ⌘Q): never a force-quit, so apps can
/// still prompt to save. This is the safe groundwork for an eventual, opt-in
/// "clear the decks" feature — nothing here ever fires on its own.
public struct DebugView: View {
    @ObservedObject var vm: SessionViewModel
    @State private var confirmCloseAll = false
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 8) {
                    DevGuardView(vm: vm)
                    Text("running apps · graceful quit")
                        .font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                    ForEach(vm.runningApps) { app in
                        RunningAppRow(app: app) { vm.closeApp(pid: app.id) }
                    }
                }
                .padding(20)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .onAppear { vm.refreshRunningApps() }
    }

    private var header: some View {
        VStack(spacing: 14) {
            HStack {
                pill("← back") { vm.showingDebug = false }
                Spacer()
                pill("↻ refresh") { vm.refreshRunningApps() }
            }
            VStack(spacing: 4) {
                Text("🛠 capability debug").font(Theme.rounded(24, .bold)).foregroundStyle(Theme.ink)
                Text("\(vm.runningApps.count) apps open · graceful quit only, never a force-quit")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.muted)
            }
            Button { confirmCloseAll = true } label: {
                Text("quit everything except intentful")
                    .font(Theme.rounded(13, .bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain).handCursor()
            .confirmationDialog("quit every other app? each can still prompt to save.",
                                isPresented: $confirmCloseAll, titleVisibility: .visible) {
                Button("quit them all", role: .destructive) { vm.closeAllExceptSelf() }
                Button("cancel", role: .cancel) {}
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .paperPill()
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// One running-app row: real icon, name, bundle id, and a graceful-quit button
/// (suppressed for ourselves). Shared by the debug list + the snapshot harness.
public struct RunningAppRow: View {
    let app: RunningAppInfo
    var onQuit: () -> Void
    public init(app: RunningAppInfo, onQuit: @escaping () -> Void) { self.app = app; self.onQuit = onQuit }

    public var body: some View {
        HStack(spacing: 12) {
            AppIcon(target: .app(bundleID: app.bundleID ?? "", name: app.name))
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8))   // small-icon metric (off the card/tile scale by design)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name + (app.isSelf ? " · us" : ""))
                    .font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.ink)
                Text(app.bundleID ?? "—")
                    .font(Theme.rounded(10)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            if app.isSelf {
                Text("ourselves").font(Theme.rounded(11, .medium)).foregroundStyle(Theme.muted)
            } else {
                Button(action: onQuit) {
                    Text("quit").font(Theme.rounded(12, .bold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 13).padding(.vertical, 6)
                        .paperPill(fill: Theme.tile)
                }
                .buttonStyle(.plain).handCursor()
                .help("gracefully quit \(app.name)")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        // the "us" row gets an accent border to stand out from the quittable rows
        .paperCard(Theme.Radius.chip, border: app.isSelf ? Theme.accent : Theme.line2)
    }
}
