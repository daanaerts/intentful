import FamilyControls
import ManagedSettings
import DeviceActivity
import SwiftUI

@available(macOS 14.0, *)
@MainActor
func probe() async {
    // authorization
    let center = AuthorizationCenter.shared
    _ = center.authorizationStatus
    try? await center.requestAuthorization(for: .individual)

    // selection + tokens
    var sel = FamilyActivitySelection()
    let appTokens: Set<ApplicationToken> = sel.applicationTokens
    sel.applicationTokens = appTokens

    // managed settings store + shield
    let store = ManagedSettingsStore()
    store.shield.applications = appTokens.isEmpty ? nil : appTokens
    store.clearAllSettings()
}

@available(macOS 14.0, *)
struct ProbeView: View {
    @State var sel = FamilyActivitySelection()
    var body: some View {
        // The picker — the big macOS-availability question.
        FamilyActivityPicker(selection: $sel)
    }
}
