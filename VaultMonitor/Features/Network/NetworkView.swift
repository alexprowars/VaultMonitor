import SwiftUI

struct NetworkView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: NetworkViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                PanelTabs(section: $vm.section, titles: [tr("Interfaces"), tr("Listening ports"), tr("Connections"), "iperf3"])
                Spacer()
                if vm.section != 3 { SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 255) }
            }
            if model.sections.checkingSoftware {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.section == 3 {
                if !vm.speed.existingOnly, let plan = model.sections.inventory?.plan(for: .iperf) {
                    SoftwareOffer(plan: plan, useExisting: { vm.speed.existingOnly = true })
                } else {
                    SpeedTestView(connection: connection, test: vm.speed)
                }
            } else if let plan = model.sections.inventory?.plan(for: .network) { SoftwareOffer(plan: plan) }
            else if vm.section == 0 {
                let interfacesList = vm.visibleInterfaces
                RecordList(rows: interfacesList, error: vm.interfaces.error, loading: vm.interfaces.loading) { item in
                    interface(item)
                }
                .task(id: model.refreshID) {
                    await vm.loadInterfaces(on: connection, revision: model.refreshID)
                }
            } else {
                let rows = vm.visibleSockets
                Text(tr("Process names and PIDs are visible only with sufficient permissions."))
                    .font(.caption).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
                RecordList(rows: rows, error: vm.sockets.error, loading: vm.sockets.loading) { item in
                    socket(item)
                }.task(id: model.refreshID) {
                    await vm.loadSockets(on: connection, revision: model.refreshID)
                }
            }
        }.onChange(of: vm.section) { vm.query = "" }
    }

    private func interface(_ item: NetInterface) -> some View {
        let rx = item.received.map(Format.bytes) ?? "—", tx = item.sent.map(Format.bytes) ?? "—"
        return Button {
            model.inspect(.details(item.id, "network", { [(tr("Status"), item.state), ("MAC", item.mac), ("MTU", String(item.mtu)),
                ("IP", item.addresses.joined(separator: "\n")), (tr("Received"), rx), (tr("Sent"), tx)] }))
        } label: {
            HStack(spacing: Spacing.row) {
                Glyph(name: "network", size: 34)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.id).fontWeight(.semibold)
                        StateLabel(text: item.state, color: item.state == "UP" ? Palette.green : Palette.muted)
                    }
                    Text(item.mac + " · MTU \(item.mtu)").foregroundStyle(Palette.muted)
                }
                Spacer()
                Text(item.addresses.joined(separator: "\n")).monospaced().lineLimit(3).truncationMode(.middle)
                VStack(alignment: .trailing, spacing: Spacing.tight) {
                    Label(rx, systemImage: "arrow.down")
                    Label(tx, systemImage: "arrow.up")
                }.monospacedDigit().foregroundStyle(Palette.accent).frame(width: 105, alignment: .trailing)
            }.padding(Spacing.row).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func socket(_ item: SocketRow) -> some View {
        let process = item.owners.joined(separator: ", ")
        return Button {
            model.inspect(.details(item.local, "cable.connector", {
                [(tr("Protocol"), item.transport), (tr("State"), item.state), (tr("Local address"), item.local),
                 (tr("Peer"), item.peer), (tr("Process") + " · PID", process.isEmpty ? "—" : process),
                 ("Recv-Q / Send-Q", item.queues)]
            }))
        } label: {
            HStack(spacing: Spacing.control) {
                Text(item.transport).fontWeight(.semibold).foregroundStyle(Palette.accent).frame(width: 42)
                Text(item.local).monospaced().frame(maxWidth: .infinity, alignment: .leading)
                if !item.listener {
                    Image(systemName: "arrow.right").foregroundStyle(Palette.muted)
                    Text(item.peer).monospaced().frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(item.state).font(.caption).foregroundStyle(Palette.muted)
                Text(process.isEmpty ? "—" : process).frame(width: 150, alignment: .trailing)
            }.lineLimit(1).truncationMode(.middle).padding(Spacing.row).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
