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
            SettingsRow {
                Text(tr("Connect at launch"))
            } control: {
                serverPicker
            }
            SettingsToggle(title: tr("Automatically reconnect after a lost SSH connection"), isOn: $autoReconnect)
        }
        SettingsGroup(title: tr("Menu Bar")) {
            SettingsToggle(title: tr("Show server CPU and RAM while connected"), isOn: $showMenuMetrics)
        }
        SettingsGroup(title: tr("Overview refresh interval"),
                      detail: tr("Shorter intervals update the charts more often and increase SSH traffic.")) {
            SettingsRow {
                Text(tr("Interval"))
            } control: {
                PanelTabs(selection: Binding(get: { Preferences.interval(seconds) }, set: { seconds = $0 }),
                          values: Preferences.intervals, label: tr("Overview refresh interval")) {
                    tr("\(String($0)) sec")
                }
            }
        }
    }

    private var serverPicker: some View {
        let ids = servers.map { $0.id.uuidString }
        let selection = Binding(get: { ids.contains(startupServer) ? startupServer : "" },
                                set: { startupServer = $0 })
        return FieldMenu(label: tr("Connect at launch"), selection: selection, values: [""] + ids,
                         height: LayoutMetrics.settingsControlHeight.upperBound, wraps: true) { id in
            guard let server = servers.first(where: { $0.id.uuidString == id }) else { return tr("Off") }
            return server.name + " · " + server.value.address
        }.frame(minWidth: 210).disabled(servers.isEmpty)
    }
}
