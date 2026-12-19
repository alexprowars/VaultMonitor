import SwiftUI

struct AccessSettings: View {
    @Environment(Workspace.self) private var model

    var body: some View {
        let access = model.access
        VStack(alignment: .leading, spacing: 7) {
            Toggle(isOn: Binding(get: { access.enabled }, set: { enabled in
                Task { await access.authenticate(setting: enabled) }
            })) {
                Label(tr("Protect VaultMonitor with Touch ID"), systemImage: "touchid").font(.headline)
            }.disabled(access.busy || (!access.enabled && !access.available))
            Text(!access.enabled && !access.available ? tr("Touch ID is unavailable. Check your Mac settings.") :
                 tr("VaultMonitor locks at launch, when the window is minimized, when the app is hidden and when the Mac sleeps. Your Mac password also unlocks the app. SSH sessions stay open."))
                .font(.callout).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let error = access.error { Notice(text: error) }
        }
        .onDisappear { access.error = nil }
    }
}
