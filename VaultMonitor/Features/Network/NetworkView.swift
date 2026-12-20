import SwiftUI

struct NetworkView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: NetworkViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            NetworkToolbar(vm: vm)
            switch vm.section {
            case .firewall:
                RequiresSoftware(.ufw) { FirewallView(connection: connection, vm: vm.firewall) }
            case .speed:
                if model.sections.checkingSoftware {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !vm.speed.existingOnly, let plan = model.sections.inventory?.plan(for: .iperf) {
                    SoftwareOffer(plan: plan, useExisting: { vm.speed.existingOnly = true })
                } else {
                    SpeedTestView(connection: connection, test: vm.speed)
                }
            case .interfaces:
                RequiresSoftware(.network) {
                    RecordList(rows: vm.visibleInterfaces, error: vm.interfaces.error, loading: vm.interfaces.loading) { item in
                        interface(item)
                    }.task(id: model.refreshID) {
                        await vm.loadInterfaces(on: connection, revision: model.refreshID)
                    }
                }
            case .ports, .connections:
                RequiresSoftware(.network) {
                    Text(tr("Process names and PIDs are visible only with sufficient permissions."))
                        .font(.caption).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
                    RecordList(rows: vm.visibleSockets, error: vm.sockets.error, loading: vm.sockets.loading) { item in
                        socket(item)
                    }.task(id: model.refreshID) {
                        await vm.loadSockets(on: connection, revision: model.refreshID)
                    }
                }
            }
        }.onChange(of: vm.section) {
            vm.query = ""
            if case .details = model.inspection { model.inspection = nil }
        }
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

struct NetworkToolbar: View {
    @Environment(Workspace.self) private var model
    @Bindable var vm: NetworkViewModel

    var body: some View {
        HStack(spacing: Spacing.small) {
            ViewThatFits(in: .horizontal) {
                tabs(compact: false)
                tabs(compact: true)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            // Reserve the same width so the tab labels stay put even on iperf3.
            ZStack {
                if !model.sections.checkingSoftware {
                    switch vm.section {
                    case .firewall:
                        if model.sections.inventory?.missing(.ufw) != true {
                            @Bindable var firewall = vm.firewall
                            SearchBox(query: $firewall.query, hint: tr("Search"))
                        }
                    case .interfaces, .ports, .connections:
                        if model.sections.inventory?.missing(.network) != true {
                            SearchBox(query: $vm.query, hint: tr("Search"))
                        }
                    case .speed: EmptyView()
                    }
                }
            }.frame(minWidth: 112, maxWidth: 255)
        }
    }

    private func tabs(compact: Bool) -> some View {
        Picker(tr("Category"), selection: $vm.section) {
            Text(tr("Interfaces")).tag(NetworkTab.interfaces)
            Text(compact ? tr("Ports") : tr("Listening ports")).tag(NetworkTab.ports)
            Text(tr("Connections")).tag(NetworkTab.connections)
            Text("iperf3").tag(NetworkTab.speed)
            Text(tr("Firewall")).tag(NetworkTab.firewall)
        }.panelTabStyle().fixedSize()
    }
}
