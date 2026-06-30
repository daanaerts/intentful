import SwiftUI
import AppKit
import IntentfulCore

// The block notice — our OWN floating panel, NOT a system notification.
//
// Why our own window: macOS/iOS **Focus** suppresses notifications, and our users
// are almost always in a Focus while working — so a `UNUserNotification` would be
// silently swallowed exactly when we need it. A panel we draw ourselves is immune
// (the floating capsule already floats over everything during a session, Focus or
// not). This is Variant 2 from the ENFORCEMENT.md B2 design — now the primary.
//
// ── OPTIONS WE'RE STILL EVALUATING (the central block UX — see ENFORCEMENT.md B2) ──
//  • "allow this session" — this app IS legit for this intent → facilitate the LEGITIMATE.
//  • "just 5 min"         — a CONTAINED indulgence → facilitate the LAPSE without letting
//    the user eject from intentful and spiral. 5-min window / auto re-park / the
//    3×-in-a-row follow-up are all OPEN questions.

/// The compact, warm "parked" card shown by `BlockToastController`.
public struct BlockToastView: View {
    let targetName: String
    let bundleID: String
    let intent: String
    var onAllow: () -> Void
    var onIndulge: () -> Void
    var onAlwaysBlock: () -> Void
    var onDismiss: () -> Void

    public init(targetName: String, bundleID: String, intent: String,
                onAllow: @escaping () -> Void, onIndulge: @escaping () -> Void,
                onAlwaysBlock: @escaping () -> Void = {}, onDismiss: @escaping () -> Void) {
        self.targetName = targetName; self.bundleID = bundleID; self.intent = intent
        self.onAllow = onAllow; self.onIndulge = onIndulge
        self.onAlwaysBlock = onAlwaysBlock; self.onDismiss = onDismiss
    }

    // A native macOS notification-banner: system material, system label colors,
    // app icon, neutral action chips. It announces the park; it isn't a wall.
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AppIcon(target: .app(bundleID: bundleID, name: targetName))
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("not this session")
                        .font(Theme.ui(11, .semibold)).foregroundStyle(.secondary)
                    Text(intent.isEmpty ? "\(targetName) will keep till you're done"
                                        : "\(targetName) isn't part of “\(intent)”")
                        .font(Theme.ui(13, .semibold)).foregroundStyle(.primary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).handCursor()
            }
            HStack(spacing: 8) {
                Button("allow this session", action: onAllow).buttonStyle(AmbientButtonStyle())
                Button("just 5 min", action: onIndulge).buttonStyle(AmbientButtonStyle())
                Spacer(minLength: 0)
            }
            // "make it stick" — promote this app to a standing rabbit-hole (the strong
            // warm pause, every session). Quiet, secondary; born at the moment you feel the pull.
            Button(action: onAlwaysBlock) {
                Label("always slow this down", systemImage: "tortoise")
                    .font(Theme.ui(11.5, .medium)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).handCursor()
            .help("Make \(targetName) a rabbit-hole — slowed every session")
        }
        .padding(13)
        .frame(width: 340, alignment: .leading)
        .ambientCard(radius: Theme.Radius.banner)
    }
}

/// Hosts the toast in a non-activating floating panel that follows across Spaces and
/// over full-screen apps (same mechanism as the capsule → Focus-immune). Transient:
/// the **park** is what enforces; this is just the few-second notice + options.
@MainActor
public final class BlockToastController {
    private var panel: NSPanel?
    private var timer: Timer?
    public init() {}

    public func present(targetName: String, bundleID: String, intent: String,
                        onAllow: @escaping () -> Void, onIndulge: @escaping () -> Void,
                        onAlwaysBlock: @escaping () -> Void = {}) {
        dismiss()
        let view = BlockToastView(
            targetName: targetName, bundleID: bundleID, intent: intent,
            onAllow: { [weak self] in onAllow(); self?.dismiss() },
            onIndulge: { [weak self] in onIndulge(); self?.dismiss() },
            onAlwaysBlock: { [weak self] in onAlwaysBlock(); self?.dismiss() },
            onDismiss: { [weak self] in self?.dismiss() })

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 110),
                        styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.contentView = NSHostingView(rootView: view)
        position(p)
        p.orderFrontRegardless()
        panel = p

        // Transient — fades after a few seconds. Re-opening the app re-shows it.
        timer = Timer.scheduledTimer(withTimeInterval: 7, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
    }

    public func dismiss() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
    }

    private func position(_ p: NSPanel) {
        guard let content = p.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let w = max(size.width, 340), h = max(size.height, 96)
        if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            // top-center, tucked just under where the capsule sits
            p.setFrame(NSRect(x: vf.midX - w / 2, y: vf.maxY - h - 76, width: w, height: h), display: true)
        }
    }
}
