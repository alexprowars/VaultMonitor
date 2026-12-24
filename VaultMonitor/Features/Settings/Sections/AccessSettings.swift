import SwiftUI

struct AccessSettings: View {
    @Environment(Workspace.self) private var model

    var body: some View {
        let access = model.access
        let unavailable = !access.enabled && !access.available
        let note = unavailable ? tr("Touch ID is unavailable. Check your Mac settings.") :
            tr("VaultMonitor locks at launch, when the window is minimized, when the app is hidden and when the Mac sleeps. Your Mac password also unlocks the app. SSH sessions stay open.")
        SettingsGroup(title: tr("App Lock"), detail: note) {
            SettingsToggle(title: tr("Protect VaultMonitor with Touch ID"), symbol: "touchid",
                           isOn: Binding(get: { access.enabled }, set: { enabled in
                               Task { await access.authenticate(setting: enabled) }
                           }))
                .disabled(access.busy || unavailable)
            SettingsToggle(title: tr("Confirm critical operations with Touch ID"),
                           detail: tr("Requires a fingerprint for server changes, power, package operations and remote file edits. Commands typed in interactive consoles are outside this protection."), symbol: "hand.raised",
                           isOn: Binding(get: { access.protectsChanges }, set: { enabled in
                               Task { await access.setChangeProtection(enabled) }
                           })).disabled(access.busy || !access.available)
            if access.enabled {
                SettingsRow {
                    Text("⇧⌘L").foregroundStyle(Palette.muted)
                } control: {
                    Button(tr("Lock VaultMonitor")) { model.lock() }
                        .buttonStyle(ActionStyle()).disabled(access.busy)
                }
            }
            if let error = access.error { Notice(text: error).padding(.vertical, Spacing.compact) }
        }
        .onDisappear { access.error = nil }
    }
}
