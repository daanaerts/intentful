import SwiftUI
import AppKit
import Combine
import IntentfulCore

/// The floating capsule contents — compact, always-readable over any background.
public struct CapsuleHUD: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }

    // Dynamic-Island treatment: a solid near-black pill, one flat coral accent
    // (the ring), and a single glanceable line — no eyebrow, no action button
    // (done lives in the menu-bar popover). Reads like an OS status surface, not
    // a branded panel. (Always dark — like the real Island — so it ignores scheme.)
    public var body: some View {
        HStack(spacing: 8) {
            ring
            Text(title)
                .font(Theme.ui(13, .semibold)).foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: 230, alignment: .leading)
        }
        .padding(.leading, 7).padding(.trailing, 13).padding(.vertical, 6)
        .background(Theme.island, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.10)))
        .fixedSize()
    }

    private var title: String {
        switch vm.phase {
        case .onBreak: return "🎟️ \(vm.breakRemainingLabel) left"
        case .expired: return "time's up 🌱"
        default: return vm.intentSummary.isEmpty ? "what are you doing?" : vm.intentSummary
        }
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: 3.5)
            Circle().trim(from: 0, to: max(0.04, min(1, fraction)))
                .stroke(Theme.accentBright, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(vm.timeLabel).font(Theme.mono(9, .semibold)).foregroundStyle(.white)
                .minimumScaleFactor(0.6).lineLimit(1)
        }
        .frame(width: 30, height: 30)
    }

    // Time LEFT — full at the start, draining to empty (a glanceable countdown).
    private var fraction: Double {
        guard let t = vm.totalMinutes, t > 0 else { return 1 }
        return max(0, 1 - vm.elapsed / (Double(t) * 60))
    }
}

/// Hosts the capsule in a non-activating floating panel that follows you across
/// Spaces and over full-screen apps. Safe-tier: it's just a window.
@MainActor
public final class FloatingCapsuleController {
    private let panel: NSPanel
    private var cancellables = Set<AnyCancellable>()

    public init(vm: SessionViewModel) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 56),
                        styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                        backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: CapsuleHUD(vm: vm))

        vm.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.update(phase) }
            .store(in: &cancellables)
        update(vm.phase)
    }

    private func update(_ phase: SessionPhase) {
        if phase == .idle {
            panel.orderOut(nil)
        } else {
            position()
            panel.orderFrontRegardless()
        }
    }

    private func position() {
        guard let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        // Hug the content exactly — no min-width floor — so the panel and the
        // pill share a center and it stays screen-centered at any intent length.
        let size = content.fittingSize
        let w = max(size.width, 1), h = max(size.height, 1)
        if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            panel.setFrame(NSRect(x: vf.midX - w / 2, y: vf.maxY - h - 12, width: w, height: h), display: true)
        }
    }
}
