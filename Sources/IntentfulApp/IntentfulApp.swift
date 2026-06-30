import SwiftUI
import AppKit
import IntentfulUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: MorphingIslandController?
    private var watcher: AppActivationWatcher?
    private var panic: PanicHotKey?
    /// Set only by the explicit "quit intentful" path. ⌘Q / closing the window otherwise just
    /// hides us — the menu bar + notch (and the always-on block list) keep running (ADR-0019).
    private var reallyQuit = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // The always-on-top morphing island (capsule + block in one), shared session.
        island = MorphingIslandController(vm: .shared)
        // App-activation friction (always-on during a session, bounded by the dev
        // guard's armed set) + a global panic hotkey to drop it for the session.
        let w = AppActivationWatcher(vm: .shared)
        watcher = w
        panic = PanicHotKey { MainActor.assumeIsolated { w.panic() } }
        // The MCP relay bridge (MCP-GATE Phase 4): watch the drop-dir, judge alignment
        // requests in-app, reconcile parked ideas. Reads/writes only the local mcp/ dir.
        SessionViewModel.shared.startMCP()
    }

    // ⌘Q (and the app-menu Quit) route here. Unless it's a deliberate quit, we DON'T die:
    // intentful is a menu-bar/notch resident, so closing the window just hides it and the ambient
    // island + always-on block list keep running. The real exit is "quit intentful" in the menu
    // bar → requestQuit(). (Force-quit still kills us — a watchdog daemon is the separate, deferred
    // step for that; see DECISIONS ADR-0019.)
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if reallyQuit { return .terminateNow }
        hideToBackground()
        return .terminateCancel
    }

    // Closing the last window (red button / ⌘W) must not quit us either.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Hide every real window and drop the Dock icon → pure menu-bar + notch presence.
    private func hideToBackground() {
        for window in NSApp.windows where window.canBecomeMain && !(window is NSPanel) {
            window.orderOut(nil)
        }
        NSApp.setActivationPolicy(.accessory)
    }

    /// The true exit — wired to the menu bar's "quit intentful".
    func requestQuit() {
        reallyQuit = true
        NSApp.terminate(nil)
    }
}

@main
struct IntentfulApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var vm = SessionViewModel.shared

    var body: some Scene {
        // A single window (not a group): closing it leaves us resident; reopening focuses the
        // same instance. `id` lets the menu bar / island summon it (openWindow / reveal). ADR-0019.
        Window("intentful", id: IntentfulWindow.main) {
            RootView(vm: vm)
        }
        .windowStyle(.hiddenTitleBar)
        // Keyboard-first: every command lives in the menu bar with its key, the
        // primary discovery layer (ADR-0014). The Home view also reveals these on
        // hold-⌘ and in the ⌘/ cheat sheet.
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("settings…") { vm.showingSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("intent") {
                Button("start intentful session") { vm.startInline() }
                Button("duration…") { vm.pendingHomeCommand = .duration }
                    .keyboardShortcut("d", modifiers: .command)
                Button("add an app or site…") { vm.pendingHomeCommand = .omniAdd }
                    .keyboardShortcut("k", modifiers: .command)
                Button("recall a recent intent") { vm.pendingHomeCommand = .recall }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("get out of jail free") { vm.takeBreak() }
                    .keyboardShortcut("j", modifiers: .command)
                Divider()
                Button("keyboard shortcuts") { vm.showCheatSheet.toggle() }
                    .keyboardShortcut("/", modifiers: .command)
                Button("debug") { vm.showingDebug = true }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        // Always-there anchor in the menu bar.
        MenuBarExtra {
            MenuPanel(vm: vm, onQuit: { delegate.requestQuit() })
        } label: {
            // A monochrome filled circle — standard macOS menu-bar treatment (a
            // template symbol: adapts to light/dark, highlights on hover) — plus the
            // at-a-glance session progress (nothing but the dot when idle).
            HStack(spacing: 4) {
                Image(systemName: "circle.fill")
                // On notched Macs the notch island already shows the time — keep the
                // menu bar a bare dot. Only surface minutes where there's no island time.
                if vm.menuBarShowsTime, !vm.menuBarTitle.isEmpty { Text(vm.menuBarTitle) }
            }
            // Invisible: lets an AppKit reveal (the island tap, when the window was closed)
            // summon the window even though no SwiftUI window is mounted to host openWindow.
            .background(RevealReceiver())
        }
        .menuBarExtraStyle(.window)
    }
}
