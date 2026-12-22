import SwiftUI
import SwiftData

struct MonitoringSettings: View {
    @Query(sort: \SavedServer.name) private var servers: [SavedServer]
    @AppStorage(Preferences.startupServerKey) private var startupServer = ""
    @AppStorage("autoReconnect") private var autoReconnect = true
    @AppStorage(Preferences.menuKey) private var showMenuMetrics = true
    @AppStorage(Preferences.refreshKey) private var seconds = Preferences.defaultInterval

    var body: some View {
        AgentSettings()
        SettingsGroup(title: "SSH") {
            Picker(tr("Connect at launch"), selection: $startupServer) {
                Text(tr("Off")).tag("")
                ForEach(servers) { profile in
                    Text(profile.name + " · " + profile.value.address).tag(profile.id.uuidString)
                }
            }.lineLimit(1).disabled(servers.isEmpty)
            Divider()
            Toggle(tr("Automatically reconnect after a lost SSH connection"), isOn: $autoReconnect)
        }
        SettingsGroup(title: tr("Menu Bar")) {
            Toggle(tr("Show server CPU and RAM while connected"), isOn: $showMenuMetrics)
        }
        SettingsGroup(title: tr("Overview refresh interval"),
                      detail: tr("Shorter intervals update the charts more often and increase SSH traffic.")) {
            HStack(spacing: Spacing.small) {
                ForEach(Preferences.intervals, id: \.self) { value in
                    let selected = Preferences.interval(seconds) == value
                    Button { seconds = value } label: {
                        Text(tr("\(String(value)) sec")).monospacedDigit()
                            .frame(maxWidth: .infinity).frame(height: 30).barControl(selected: selected)
                            .foregroundStyle(selected ? Palette.accent : Palette.text)
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
