import SwiftUI
import AppKit
import IntentfulUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: MorphingIslandController?
    private var watcher: AppActivationWatcher?
    private var panic: PanicHotKey?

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
    }
}

@main
struct IntentfulApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var vm = SessionViewModel.shared

    var body: some Scene {
        WindowGroup {
            RootView(vm: vm)
        }
        .windowStyle(.hiddenTitleBar)

        // Always-there anchor in the menu bar.
        MenuBarExtra {
            MenuPanel(vm: vm, onOpen: { NSApp.activate(ignoringOtherApps: true) })
        } label: {
            // A monochrome filled circle — standard macOS menu-bar treatment (a
            // template symbol: adapts to light/dark, highlights on hover) — plus the
            // at-a-glance session progress (nothing but the dot when idle).
            HStack(spacing: 4) {
                Image(systemName: "circle.fill")
                if !vm.menuBarTitle.isEmpty { Text(vm.menuBarTitle) }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
