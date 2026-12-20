import SwiftUI

struct SecurityView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: SecurityViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                PanelTabs(section: $vm.section, titles: [tr("SSH logins"), "Fail2Ban"])
                Spacer()
                if vm.section == 0 || (!model.sections.checkingSoftware && model.sections.inventory?.missing(.fail2ban) != true) {
                    SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 250)
                    IconButton("doc.text", tr("Logs")) { model.openLogs(.journal(vm.section == 0 ? "ssh.service" : "fail2ban.service")) }
                }
            }
            if vm.section == 0 { history } else { RequiresSoftware(.fail2ban) { blocked } }
        }.onChange(of: vm.section) { vm.query = "" }
    }

    private var history: some View {
        let rows = vm.visibleLogins
        return VStack(spacing: Spacing.control) {
            HStack {
                PanelTabs(section: $vm.filter, titles: [tr("All"), tr("Successful"), tr("Unsuccessful")])
                Spacer()
                Text(tr("Based on the last 1,000 SSH events")).font(.caption).foregroundStyle(Palette.muted)
            }
            RecordList(rows: rows, error: vm.logins.error, loading: vm.logins.loading) { item in
                HStack(spacing: Spacing.row) {
                    Image(systemName: item.accepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(item.accepted ? Palette.green : Palette.red)
                    if let date = item.entry.date {
                        Text(date, format: .dateTime.day().month().hour().minute().second()).monospacedDigit()
                            .foregroundStyle(Palette.muted).frame(width: 132, alignment: .leading)
                    }
                    Text(item.entry.message).textSelection(.enabled)
                    Spacer(minLength: 0)
                }.padding(Spacing.row)
            }
        }.task(id: model.refreshID) {
            await vm.loadHistory(on: connection, revision: model.refreshID)
        }
    }

    private var blocked: some View {
        VStack(spacing: Spacing.row) {
            if let error = vm.jails.error { Notice(text: error); Spacer() }
            else if let names = vm.jails.value, !names.isEmpty {
                HStack {
                    Picker(tr("Jail"), selection: $vm.jail) {
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }.frame(maxWidth: 230)
                    Spacer()
                    if let data = vm.bans.value {
                        Text(tr("Failures") + " · \(data.failures)")
                        Text(tr("Total bans") + " · \(data.total)")
                    }
                }
                Text(tr("Blocked IP addresses") + " · \(vm.bans.value?.blocked.count ?? 0)").font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let rows = vm.visibleBans
                RecordList(rows: rows, error: vm.bans.error, loading: vm.bans.loading) { item in
                    HStack {
                        Image(systemName: "lock.shield").foregroundStyle(Palette.red)
                        Text(item.id).monospaced().textSelection(.enabled)
                        Spacer()
                        Button(tr("Unblock")) {
                            if let data = vm.bans.value { model.propose { try data.unban(item.id, jail: vm.jail) } }
                        }.buttonStyle(ActionStyle()).disabled(model.changing || vm.bans.loading)
                    }.padding(Spacing.control)
                }
                .task(id: vm.jail + model.refreshID.uuidString) {
                    await vm.loadBans(on: connection, revision: model.refreshID)
                }
            } else {
                if vm.jails.loading { ProgressView() } else { Text(tr("No active jails")) }
                Spacer()
            }
        }.task(id: model.refreshID) {
            await vm.loadJails(on: connection, revision: model.refreshID)
        }
    }
}
