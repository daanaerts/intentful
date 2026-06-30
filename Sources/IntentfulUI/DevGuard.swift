import SwiftUI
import IntentfulCore

// MARK: - Dev enforcement guard (a blast-radius limiter for building the scary part)
//
// While we build the disruptive actuator (hide / block on activation), we DON'T
// want a single toggle to suddenly enforce against every app on the machine. So
// enforcement is gated: only targets on the **armed list** actually get
// friction/block. Everything else that *would* have been enforced is
// **shadow-logged** — deduped + counted, shown in the debug screen, and left
// completely alone (no hide, no panel, no notification spam). Flip the guard off
// only when you deliberately mean "enforce everything."

/// One deduped "we would have enforced this" record (the shadow log row).
public struct ShadowEvent: Identifiable, Equatable, Sendable {
    public let id: String        // stable key: bundle id, else normalized name
    public var name: String
    public var kind: String      // "pause" or "block" — what enforcement WOULD have done
    public var isSite: Bool
    public var count: Int
    public var lastSeen: Date
    public init(id: String, name: String, kind: String, isSite: Bool, count: Int, lastSeen: Date) {
        self.id = id; self.name = name; self.kind = kind
        self.isSite = isSite; self.count = count; self.lastSeen = lastSeen
    }
}

/// The dev-guard panel for the 🛠 debug screen: status + armed list + shadow log.
/// Lets you promote a shadow-logged app to "armed" in one tap to test it for real,
/// and disarm anything you don't want disrupting you mid-iteration.
public struct DevGuardView: View {
    @ObservedObject var vm: SessionViewModel
    public init(vm: SessionViewModel) { self.vm = vm }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusRow
            Text(vm.devGuardArmed
                 ? "only the armed targets below actually get friction/block. everything else that would be enforced is listed under “would have fired” — logged, never disrupting."
                 : "⚠️ the guard is OFF — every off-lane app will actually be enforced. only do this when you mean it.")
                .font(Theme.rounded(12)).foregroundStyle(vm.devGuardArmed ? Theme.muted : Theme.block)
                .fixedSize(horizontal: false, vertical: true)

            armedSection
            shadowSection
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(Theme.Radius.chip, border: vm.devGuardArmed ? Theme.line2 : Theme.block)
    }

    private var statusRow: some View {
        HStack {
            Text(vm.devGuardArmed ? "🛡️ dev guard · armed" : "⚠️ dev guard · off")
                .font(Theme.rounded(16, .bold)).foregroundStyle(vm.devGuardArmed ? Theme.ink : Theme.block)
            Spacer()
            Button { vm.devGuardArmed.toggle() } label: {
                Text(vm.devGuardArmed ? "enforce all (disarm)" : "re-arm")
                    .font(Theme.rounded(12, .bold))
                    .foregroundStyle(vm.devGuardArmed ? Theme.onAccent : Theme.ink)
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .background(vm.devGuardArmed ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.tile), in: Capsule())
            }
            .buttonStyle(.plain).handCursor()
        }
    }

    private var armedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("armed · \(vm.armedTargets.count) — these can actually be blocked")
                .font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.muted)
            ForEach(vm.armedTargets, id: \.self) { t in
                row(name: t.name, sub: t.type == .site ? "site" : (t.bundleID ?? "app"),
                    isSite: t.type == .site, bundleID: t.bundleID,
                    trailing: ("disarm", { vm.setArmed(t, false) }))
            }
        }
    }

    @ViewBuilder private var shadowSection: some View {
        if !vm.shadowLog.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("would have fired · \(vm.shadowLog.count) (logged, not disrupted)")
                        .font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("clear") { vm.clearShadowLog() }
                        .buttonStyle(.plain).handCursor()
                        .font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.muted)
                }
                ForEach(vm.shadowLog) { e in
                    row(name: e.name,
                        sub: "would \(e.kind) · ×\(e.count) · \(ago(e.lastSeen))",
                        isSite: e.isSite, bundleID: e.isSite ? nil : e.id,
                        trailing: ("arm", { vm.armFromShadow(e) }))
                }
            }
        }
    }

    private func row(name: String, sub: String, isSite: Bool, bundleID: String?,
                     trailing: (String, () -> Void)) -> some View {
        HStack(spacing: 10) {
            if isSite {
                Image(systemName: "globe").font(.system(size: 16)).foregroundStyle(Theme.muted).frame(width: 26)
            } else {
                AppIcon(target: .app(bundleID: bundleID ?? "", name: name)).frame(width: 26, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.ink)
                Text(sub).font(Theme.rounded(10)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            Button(trailing.0, action: trailing.1)
                .buttonStyle(.plain).handCursor()
                .font(Theme.rounded(11, .bold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .paperPill(fill: Theme.tile)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .paperCard(Theme.Radius.chip)
    }

    private func ago(_ date: Date) -> String {
        let s = Int(max(0, Date().timeIntervalSince(date)))
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        return "\(s / 3600)h ago"
    }
}
