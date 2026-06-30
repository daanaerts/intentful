import SwiftUI
import IntentfulCore

/// DEPRECATED (ADR-0017): the live block surface is the notch **island**
/// (`IslandView` blocking state in `Island.swift`) — gray one-breath + the set-aside
/// wall. This full-screen interstitial is a bypassed legacy/snapshot variant; its copy
/// is kept roughly aligned to the locked voice but it is not what users see.
public struct FrictionInterstitialView: View {
    public enum Intensity { case standard, kryptonite }

    let intensity: Intensity
    let held: Bool            // "not this session" — no countdown, no auto-release, no "add to session"
    let targetName: String
    let intent: String
    let secondsRemaining: Int
    let totalSeconds: Int
    /// Offer the in-flow "always slow this down" capture (hide it once this target
    /// is already a standing rabbit-hole, where it'd be a no-op).
    let offerAlwaysBlock: Bool
    var onAddToSession: () -> Void
    var onTicket: () -> Void
    var onAlwaysBlock: () -> Void
    var onBack: () -> Void

    public init(intensity: Intensity = .standard, held: Bool = false, targetName: String, intent: String,
                secondsRemaining: Int, totalSeconds: Int, offerAlwaysBlock: Bool = true,
                onAddToSession: @escaping () -> Void = {},
                onTicket: @escaping () -> Void = {},
                onAlwaysBlock: @escaping () -> Void = {},
                onBack: @escaping () -> Void = {}) {
        self.intensity = intensity; self.held = held; self.targetName = targetName; self.intent = intent
        self.secondsRemaining = secondsRemaining; self.totalSeconds = totalSeconds
        self.offerAlwaysBlock = offerAlwaysBlock
        self.onAddToSession = onAddToSession; self.onTicket = onTicket
        self.onAlwaysBlock = onAlwaysBlock; self.onBack = onBack
    }

    // A native-feeling alert that sits over your work — system material + label
    // colors, one coral accent. Warm copy and the 🎟️ ticket stay (the one brand
    // moment); the branded green world is reserved for the destination screens.
    public var body: some View {
        VStack(spacing: 16) {
            badge
            Text("you're focusing on")
                .font(Theme.ui(12, .semibold)).foregroundStyle(.secondary)
            Text(intent)
                .font(Theme.ui(22, .bold)).foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text("\(targetName) isn't part of that.")
                .font(Theme.ui(14)).foregroundStyle(.secondary)

            if held {
                Text("not this session — it'll keep till you're done.")
                    .font(Theme.ui(13)).foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ProgressRing(fraction: fraction, label: "\(secondsRemaining)s",
                             tint: AnyShapeStyle(Theme.accent),
                             track: .primary.opacity(0.12), ink: .primary)
                    .frame(width: 108, height: 108)
                Text("is this part of what you're here for?")
                    .font(Theme.ui(13)).foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if !held {   // a held target isn't offered a one-tap "add" — the escape is the ticket
                    Button("add to this session", action: onAddToSession).buttonStyle(AmbientButtonStyle())
                }
                JailFreeCard(palette: .onAmbient, action: onTicket)
            }

            // born at the pull: make this a standing rabbit-hole (slowed every session).
            if offerAlwaysBlock {
                VStack(spacing: 7) {
                    Text("block \(targetName) every session?")
                        .font(Theme.ui(12)).foregroundStyle(.secondary)
                    Button(action: onAlwaysBlock) {
                        Label("add to block list", systemImage: "minus.circle")
                    }
                    .buttonStyle(AmbientButtonStyle())
                }
                .padding(.top, 2)
            }

            Button("← back to what I was doing", action: onBack)
                .buttonStyle(.plain).handCursor()
                .font(Theme.ui(13)).foregroundStyle(.secondary)
        }
        .padding(30)
        .frame(maxWidth: 440)
        .ambientCard(radius: Theme.Radius.card)
    }

    /// A calm, static identity badge (no breathing Orb here — this surface is the
    /// system-citizen register): an SF symbol in a soft coral tint.
    private var badge: some View {
        ZStack {
            Circle().fill(Theme.accent.opacity(0.16)).frame(width: 52, height: 52)
            Image(systemName: held ? "bookmark.fill" : "hourglass")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
    }

    // Time LEFT in the pause — full, draining to empty as the countdown runs out
    // (mirrors the "22s" number ticking down, rather than filling up).
    private var fraction: Double {
        totalSeconds <= 0 ? 0 : Double(secondsRemaining) / Double(totalSeconds)
    }
}
