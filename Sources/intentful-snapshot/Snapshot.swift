import SwiftUI
import AppKit
import IntentfulCore
import IntentfulUI

// Renders each screen to a PNG via SwiftUI's ImageRenderer — headless UI
// inspection, no window required. Usage: intentful-snapshot [outputDir]

@main
@MainActor
struct Snapshot {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let dirArg = args.first(where: { !$0.hasPrefix("--") })
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("intentful-shots").path
        let outDir = URL(fileURLWithPath: dirArg, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // --live: run a real AppKit run loop so TimelineView actually animates, then
        // screenshot the live DoneView mid-confetti. ImageRenderer never ticks a
        // TimelineView, so this is the only way to verify the animation runs.
        if args.contains("--live") {
            liveCaptureDone(in: outDir)
            return
        }

        // Home — the command field (ADR-0016). Empty: just the field + corners.
        render(GateView(vm: SessionViewModel(engine: SessionEngine())), name: "1-gate", in: outDir)

        // Type → the session assembles itself under the field; ↵ starts. No shelf.
        // refreshInline() paints the rules+learned lane synchronously (no LLM wait).
        let typed = SessionViewModel(engine: SessionEngine())
        typed.draft = "write the Q3 memo for 45 min"
        typed.refreshInline()
        render(GateView(vm: typed), name: "1b-gate-typed", in: outDir)

        // A coding intent → multiple app tiles + a site + the accent duration chip.
        let coding = SessionViewModel(engine: SessionEngine())
        coding.draft = "ship the onboarding fix"
        coding.refreshInline()
        render(GateView(vm: coding), name: "1d-home", in: outDir)

        // Debug screen rows (the capability bench). ImageRenderer can't draw the
        // live ScrollView, so we render the shared rows directly with sample apps.
        let debugApps = [
            RunningAppInfo(id: 1, name: "Safari", bundleID: "com.apple.Safari", isSelf: false),
            RunningAppInfo(id: 2, name: "Xcode", bundleID: "com.apple.dt.Xcode", isSelf: false),
            RunningAppInfo(id: 3, name: "Notes", bundleID: "com.apple.Notes", isSelf: false),
            RunningAppInfo(id: 4, name: "intentful", bundleID: "eu.intentful.app", isSelf: true),
        ]
        render(VStack(spacing: 8) {
            Text("🛠 capability debug").font(Theme.rounded(24, .bold)).foregroundStyle(Theme.ink)
            Text("4 apps open · graceful quit only, never a force-quit")
                .font(Theme.rounded(13)).foregroundStyle(Theme.muted).padding(.bottom, 8)
            ForEach(debugApps) { RunningAppRow(app: $0) {} }
        }.padding(28).frame(width: 620).background(Theme.paper), name: "9-debug", in: outDir, height: 460)

        // Dev enforcement guard panel (armed list + shadow log), seeded with sample shadow events.
        let guardVM = SessionViewModel(engine: SessionEngine())
        guardVM.previewSeedShadow([
            ShadowEvent(id: "com.apple.mail", name: "Mail", kind: "pause", isSite: false, count: 4, lastSeen: Date().addingTimeInterval(-12)),
            ShadowEvent(id: "com.tinyspeck.slackmacgap", name: "Slack", kind: "pause", isSite: false, count: 9, lastSeen: Date().addingTimeInterval(-48)),
            ShadowEvent(id: "com.spotify.client", name: "Spotify", kind: "block", isSite: false, count: 2, lastSeen: Date().addingTimeInterval(-210)),
        ])
        render(DevGuardView(vm: guardVM).padding(20).frame(width: 640).background(Theme.paper),
               name: "9b-devguard", in: outDir, height: 880)

        let shapeVM = SessionViewModel(engine: SessionEngine())
        shapeVM.draft = "write the Q3 memo"
        shapeVM.shapePreview("write the Q3 memo for 45 min")
        render(ShapingContent(vm: shapeVM).background(Theme.paper), name: "0-shaping", in: outDir, height: 1060)

        // New: settings screen (split content so ImageRenderer can draw it). Seed a couple
        // learned picks + a block-list entry so the "memory" + block sections render populated.
        let settingsEngine = SessionEngine()
        settingsEngine.setLearned(key: "deepWork", allow: [Target(type: .site, name: "figma.com"),
                                                            Target.app(bundleID: "com.apple.dt.Xcode", name: "Xcode")], block: [])
        settingsEngine.setLearned(key: "communication", allow: [Target.app(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")], block: [])
        settingsEngine.settings.kryptonite = [Target(type: .site, name: "x.com"),
                                              Target(type: .site, name: "youtube.com"),
                                              Target(type: .site, name: "reddit.com")]
        render(SettingsContent(vm: SessionViewModel(engine: settingsEngine)).background(Theme.paper),
               name: "A-settings", in: outDir, height: 1500)

        // New: the standing-rules add-picker (rabbit-hole tier), reusing the shaping grid.
        render(StandingAddSheet(vm: SessionViewModel(engine: SessionEngine()), tier: .block, onClose: {}),
               name: "A2-add-rabbithole", in: outDir, width: 480, height: 560)

        // New: clear-space screen, seeded with sample off-lane apps.
        let clearVM = SessionViewModel(engine: SessionEngine())
        clearVM.previewSeedClear([
            RunningAppInfo(id: 1, name: "Messages", bundleID: "com.apple.MobileSMS", isSelf: false),
            RunningAppInfo(id: 2, name: "Slack", bundleID: "com.tinyspeck.slackmacgap", isSelf: false),
            RunningAppInfo(id: 3, name: "Discord", bundleID: "com.hnc.Discord", isSelf: false),
            RunningAppInfo(id: 4, name: "Mail", bundleID: "com.apple.mail", isSelf: false),
        ])
        render(ClearSpaceView(vm: clearVM), name: "B-clear", in: outDir, height: 720)

        // Clear-space close lifecycle: one row mid-close (spinner), one stuck open (it put up a
        // save dialog) with the calm accent border + "try again" — we never assume it closed.
        let clearLifecycle = SessionViewModel(engine: SessionEngine())
        clearLifecycle.previewSeedClear([
            RunningAppInfo(id: 1, name: "Preview", bundleID: "com.apple.Preview", isSelf: false),
            RunningAppInfo(id: 2, name: "Pages", bundleID: "com.apple.iWork.Pages", isSelf: false),
            RunningAppInfo(id: 3, name: "Discord", bundleID: "com.hnc.Discord", isSelf: false),
        ], stuck: [1], closing: [2])
        render(ClearSpaceView(vm: clearLifecycle), name: "B2-clear-stuck", in: outDir, height: 700)

        // Shaping with a browser in the lane → the websites "Just these / open web" section shows.
        let webVM = SessionViewModel(engine: SessionEngine())
        webVM.draft = "read the Swift concurrency docs"
        webVM.shapePreview("read the Swift concurrency docs")
        render(ShapingContent(vm: webVM).background(Theme.paper), name: "0b-shaping-web", in: outDir, height: 1140)
        let safelist: [Target] = [
            Target(type: .app, name: "1Password"),
            Target(type: .app, name: "Messages"),
        ]
        let lane: [Target] = [
            Target.app(bundleID: "com.apple.dt.Xcode", name: "Xcode"),
            Target.app(bundleID: "notion.id", name: "Notion"),
            Target(type: .site, name: "github.com"),
            Target(type: .site, name: "docs.google.com"),
        ] + safelist   // always-allowed apps ride along but should be hidden from the tray
        render(FocusView(intent: "write the Q3 memo", elapsedMin: 12, totalMin: 45, expired: false,
                         openFreely: lane, safelist: safelist,
                         onDone: {}, onBreak: {}, onExtend: {}), name: "2-focus", in: outDir)
        render(FocusView(intent: "write the Q3 memo", elapsedMin: 45, totalMin: 45, expired: true,
                         onDone: {}, onBreak: {}, onExtend: {}), name: "3-expired", in: outDir)

        // Focus with NAME-ONLY app targets (no bundle id, as older saved lanes
        // store them) — verifies icon lookup still resolves the real icon.
        let nameOnlyLane: [Target] = [
            Target(type: .app, name: "Safari"), Target(type: .app, name: "Preview"),
            Target(type: .app, name: "Notes"), Target(type: .site, name: "github.com"),
        ]
        render(FocusView(intent: "write the Q3 memo", elapsedMin: 12, totalMin: 45, expired: false,
                         openFreely: nameOnlyLane, onDone: {}, onBreak: {}, onExtend: {}), name: "2b-focus-nameonly", in: outDir)
        render(DoneConfirmView(intent: "write the Q3 memo", onSucceeded: {}, onCanceled: {}, onBack: {}),
               name: "3c-done-confirm", in: outDir)
        render(ZStack { Theme.paper; ConfettiView(debugAge: 0.9) },
               name: "4b-confetti", in: outDir)
        render(DoneView(minutes: 47, intent: "write the Q3 memo", detours: 0, reclaimedHours: 9,
                        keptCount: 2, onReviewKept: {}, onContinue: {}), name: "4-done", in: outDir)
        render(BreakView(remaining: "14:32", onBack: {}), name: "5-break", in: outDir)

        // Kept-ideas review (MCP-GATE Phase 2) — the resurface/triage seam, paper register.
        // Compose KeptRows directly (like the debug screen) so ImageRenderer draws them.
        let keptEngine = SessionEngine()
        keptEngine.setIntent("ship v1 to 3 people")
        let sampleKept = [
            keptEngine.keep(summary: "survey how people work with AI",
                            capturedPrompt: "build a tally form to ask makers how they use AI day to day, where it helps and where it gets in the way…",
                            source: .spawnFork),
            keptEngine.keep(summary: "rework the onboarding copy", source: .spawnFork),
            keptEngine.keep(summary: "try a dark-mode pass on the island", source: .claudeInitiated),
        ]
        render(VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text("what you kept").font(Theme.rounded(24, .semibold)).foregroundStyle(Theme.ink)
                Text("give each one a home, or let it go.")
                    .font(Theme.rounded(14, .medium)).foregroundStyle(Theme.muted)
            }
            ForEach(sampleKept) { KeptRow(idea: $0, onDo: {}, onSchedule: {}, onLetGo: {}, onFocus: {}) }
        }.padding(28).frame(width: 720).background(Theme.paper), name: "C-kept-review", in: outDir, height: 760)

        // A faux desktop the ambient surfaces float over — so the native
        // material/alert register is judged in context, not on a flat card.
        func desktop() -> some View {
            LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.52),
                                    Color(red: 0.16, green: 0.20, blue: 0.30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        render(ZStack {
            desktop()
            Color.black.opacity(Theme.Dim.scrim)
            FrictionInterstitialView(targetName: "youtube.com", intent: "write the Q3 memo",
                                     secondsRemaining: 22, totalSeconds: 30)
        }, name: "7-friction", in: outDir)
        render(ZStack {
            desktop()
            Color.black.opacity(Theme.Dim.scrim)
            FrictionInterstitialView(intensity: .kryptonite, targetName: "x.com", intent: "write the Q3 memo",
                                     secondsRemaining: 71, totalSeconds: 90)
        }, name: "8-friction-kryptonite", in: outDir)

        // The "not this session" hold card (Phase B block render): no ring, no "add to session".
        render(ZStack {
            desktop()
            Color.black.opacity(Theme.Dim.scrim)
            FrictionInterstitialView(held: true, targetName: "Steam", intent: "write the Q3 memo",
                                     secondsRemaining: 0, totalSeconds: 0)
        }, name: "8b-not-this-session", in: outDir)

        // Block toast (Variant 2 — our own Focus-immune floating notice + options).
        render(ZStack {
            desktop()
            BlockToastView(targetName: "Steam", bundleID: "com.valvesoftware.steam",
                           intent: "write the Q3 memo", onAllow: {}, onIndulge: {}, onDismiss: {})
        }, name: "8c-block-toast", in: outDir, height: 260)

        let capVM = SessionViewModel(engine: SessionEngine())
        capVM.beginPreview("write the Q3 memo for 45 min")
        render(ZStack {
            desktop()
            CapsuleHUD(vm: capVM)
        }, name: "6-capsule", in: outDir)

        // The morphing island (ADR-0007) — three states from one black pill.
        let steam = Target.app(bundleID: "com.valvesoftware.steam", name: "Steam")
        render(ZStack { desktop()
            IslandView(mode: .collapsed, intent: "write the Q3 memo", progress: 0.36, minutesLeft: "29m left")
        }, name: "6b-island-collapsed", in: outDir, height: 200)
        // Notch-clamped collapsed: ring ear (left) · notch gap · time ear (right).
        // Black guide box = the faux notch so the ear alignment is visible.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)   // faux physical notch
                IslandView(mode: .collapsed, intent: "write the Q3 memo", progress: 0.36,
                           minutesLeft: "29m left", time: "25m",
                           clamped: true, notchSize: CGSize(width: 200, height: 38))
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6b2-island-notch", in: outDir, height: 200)
        let notch = CGSize(width: 200, height: 38)
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .more, intent: "write the Q3 memo", progress: 0.36,
                           minutesLeft: "29m left", time: "25m", clamped: true, notchSize: notch)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6c-island-hover", in: outDir, height: 280)
        // Gray one-breath (ADR-0017): LARGE — the intent is the anchor; the question names the
        // app and stays quiet; the escape is the hero; "open anyway" breathes, disabled.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .blocking, intent: "write the Q3 memo", progress: 0.36,
                           minutesLeft: "29m left", time: "25m", appTarget: steam,
                           lead: "steam", guide: "is steam part of this?",
                           isWall: false, breathSeconds: 8, offerSetAside: true,
                           clamped: true, notchSize: notch)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6d-island-breath", in: outDir, height: 440)
        // The wall (ADR-0017): a block-list target — no open button, only the way back.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .blocking, intent: "write the Q3 memo", progress: 0.36,
                           minutesLeft: "29m left", time: "25m", appTarget: steam,
                           lead: "steam", guide: "you asked to keep this shut",
                           isWall: true, clamped: true, notchSize: notch)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6d-island-wall", in: outDir, height: 300)
        // The spawn fork (MCP-GATE Phase 1): a new thread wants to spawn mid-session →
        // "now, or later?". now = zero penalty (ignoring auto-dismisses == now); later keeps it.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .fork, intent: "ship v1 to 3 people", progress: 0.36,
                           minutesLeft: "29m left", time: "25m", clamped: true, notchSize: notch,
                           taskSummary: "build a Tally survey of how people use AI", keptCount: 1)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6f-island-fork", in: outDir, height: 380)
        // The SessionStart re-anchor nudge (MCP-GATE Phase 4.5): a new Claude session opened —
        // no task yet, so awareness only: name the focus, offer the calm way back.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .fork, intent: "ship v1 to 3 people", progress: 0.36,
                           minutesLeft: "29m left", time: "25m", clamped: true, notchSize: notch,
                           keptCount: 1, forkReanchor: true)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6g-island-reanchor", in: outDir, height: 340)
        // Dormant island (no session) — empty grey ring · "off" · pinned to the notch.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .collapsed, intent: "", progress: 1, minutesLeft: "",
                           time: "", clamped: true, notchSize: notch, active: false)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6e-island-idle", in: outDir, height: 200)
        // Dormant + hover → the "start intentful session" prompt.
        render(ZStack { desktop()
            ZStack(alignment: .top) {
                Rectangle().fill(.black).frame(width: 200, height: 38)
                IslandView(mode: .more, intent: "", progress: 1, minutesLeft: "",
                           time: "", clamped: true, notchSize: notch, active: false)
            }.frame(maxWidth: .infinity, alignment: .top)
        }, name: "6e2-island-idle-hover", in: outDir, height: 240)

        // The app icon (brand mark) at full 1024 — copied into Resources + rebuilt
        // into the .icns/.appiconset by the icon pipeline.
        renderIcon(AppIconArt(size: 1024), name: "appicon-1024", in: outDir, px: 1024)

        print("wrote shots to \(outDir.path)")
    }

    /// Render a view at an exact pixel size (scale 1) — for the app-icon master.
    static func renderIcon(_ view: some View, name: String, in dir: URL, px: CGFloat) {
        let renderer = ImageRenderer(content: view.frame(width: px, height: px))
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("⚠️ failed to render \(name)")
            return
        }
        try? png.write(to: dir.appendingPathComponent("\(name).png"))
    }

    static func render(_ view: some View, name: String, in dir: URL, width: CGFloat = 940, height: CGFloat = 680) {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("⚠️ failed to render \(name)")
            return
        }
        try? png.write(to: dir.appendingPathComponent("\(name).png"))
    }

    /// Show the real DoneView in a window, let the run loop tick the confetti
    /// animation, then capture the window's live content at a few moments.
    static func liveCaptureDone(in dir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let view = DoneView(minutes: 47, intent: "write the Q3 memo", detours: 0,
                            reclaimedHours: 9, keptCount: 2, onReviewKept: {}, onContinue: {})
            .frame(width: 940, height: 680)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 940, height: 680)

        let window = NSWindow(contentRect: hosting.frame,
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        // Capture at several points across the burst's 3.4s life.
        let shots: [Double] = [1.2, 2.2, 3.2]
        for (i, t) in shots.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("live-confetti-\(i).png"))
                }
                if i == shots.count - 1 { app.terminate(nil) }
            }
        }
        app.run()
    }
}
