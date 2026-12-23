import SwiftUI

struct SecurityView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: SecurityViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, section: $vm.section, titles: [tr("SSH logins"), "Fail2Ban"])
            } trailing: {
                if vm.section == 0 || (!model.sections.checkingSoftware && model.sections.inventory?.missing(.fail2ban) != true) {
                    SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 170, maxWidth: 250)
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
                Text(tr("Based on the last 1,000 SSH events")).font(.detailText).foregroundStyle(Palette.muted)
            }
            let grid = RecordGrid(columns: [
                .init(tr("Time"), weight: 8, minimum: 156),
                .init(tr("Message"), weight: 92, minimum: 170)
            ])
            RecordList(rows: rows, error: vm.logins.error, loading: vm.logins.loading,
                       filtered: !vm.query.isEmpty || vm.filter != 0, header: { grid.header }) { item in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: item.accepted ? "checkmark.circle.fill" : "xmark.circle.fill",
                              color: item.accepted ? Palette.green : Palette.red)
                        if let date = item.entry.date {
                            Text(date, format: .dateTime.day().month().hour().minute().second()).foregroundStyle(Palette.muted)
                        } else { Text("—") }
                    }
                    Text(item.entry.message).lineLimit(nil).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.recordInsets()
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
                    }.fittedPicker(maxWidth: 230)
                    Spacer()
                    if let data = vm.bans.value {
                        Text(tr("Failures") + " · \(data.failures)")
                        Text(tr("Total bans") + " · \(data.total)")
                    }
                }
                Text(tr("Blocked IP addresses") + " · \(vm.bans.value?.blocked.count ?? 0)").font(.groupHeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let rows = vm.visibleBans
                let grid = RecordGrid(columns: [.init(tr("Address"), weight: 1)], actionsWidth: LayoutMetrics.rowActionSize)
                RecordList(rows: rows, error: vm.bans.error, loading: vm.bans.loading, filtered: !vm.query.isEmpty,
                           header: { grid.header }) { item in
                    grid.row {
                        HStack(spacing: Spacing.small) {
                            Glyph(name: "lock.shield", color: Palette.red)
                            Text(item.id).font(.codeText).textSelection(.enabled).help(item.id)
                        }
                    } commands: {
                        IconButton("lock.open", tr("Unblock"), subject: item.id) {
                            if let data = vm.bans.value { model.propose { try data.unban(item.id, jail: vm.jail) } }
                        }.disabled(model.changing || vm.bans.loading)
                    }.recordInsets()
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
