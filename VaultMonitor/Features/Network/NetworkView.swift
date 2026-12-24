import SwiftUI

struct NetworkView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: NetworkViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            NetworkToolbar(vm: vm)
            switch vm.section {
            case .traffic:
                ScrollView { TrafficHistory(connection: connection) }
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
                    let grid = RecordGrid(columns: [
                        .init(tr("Name"), weight: 34, minimum: 185),
                        .init(tr("Status"), weight: 10, minimum: 82),
                        .init(tr("Address"), weight: 46, minimum: 142),
                        .init(tr("Traffic"), weight: 10, minimum: 98, numeric: true)
                    ])
                    RecordList(rows: vm.visibleInterfaces, error: vm.interfaces.error, loading: vm.interfaces.loading,
                               filtered: !vm.query.isEmpty, selected: model.inspectorVisible ? model.inspection?.id : nil,
                               header: { grid.header }) { item in
                        interface(item, grid: grid)
                    }.task(id: model.refreshID) {
                        await vm.loadInterfaces(on: connection, revision: model.refreshID)
                    }
                }
            case .ports, .connections:
                RequiresSoftware(.network) {
                    Text(tr("Process names and PIDs are visible only with sufficient permissions."))
                        .font(.detailText).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
                    let grid = socketGrid
                    RecordList(rows: vm.visibleSockets, error: vm.sockets.error, loading: vm.sockets.loading,
                               filtered: !vm.query.isEmpty, selected: model.inspectorVisible ? model.inspection?.id : nil,
                               header: { grid.header }) { item in
                        socket(item, grid: grid)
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

    private func interface(_ item: NetInterface, grid: RecordGrid) -> some View {
        let rx = item.received.map(Format.bytes) ?? "—", tx = item.sent.map(Format.bytes) ?? "—"
        return Button {
            model.inspect(vm.inspect(item))
        } label: {
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "network")
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.id).font(.rowTitle).help(item.id)
                        Text(item.mac + " · MTU \(item.mtu)").font(.detailText).foregroundStyle(Palette.muted)
                            .help(item.mac + " · MTU \(item.mtu)")
                    }
                }
                StateLabel(.init(item.state, item.state == "UP" ? .active : item.state == "DOWN" ? .inactive : .unknown))
                Text(item.addresses.isEmpty ? "—" : item.addresses.joined(separator: "\n"))
                    .font(.codeText).lineLimit(3).truncationMode(.middle).help(item.addresses.joined(separator: "\n"))
                VStack(alignment: .trailing, spacing: Spacing.tight) {
                    Label(rx, systemImage: "arrow.down").foregroundStyle(Palette.Chart.received)
                        .accessibilityLabel(tr("Received") + " · " + rx)
                        .help(tr("Received") + " · " + rx)
                    Label(tx, systemImage: "arrow.up").foregroundStyle(Palette.Chart.sent)
                        .accessibilityLabel(tr("Sent") + " · " + tx)
                        .help(tr("Sent") + " · " + tx)
                }
            }.recordInsets(item.addresses.count > 2 ? .multiline : .detail).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var socketGrid: RecordGrid {
        var columns: [RecordGrid.Column] = [
            .init(tr("Protocol"), weight: 0, minimum: 70),
            .init(tr("Local address"), weight: 32, minimum: 120)
        ]
        if vm.section == .connections { columns.append(.init(tr("Peer"), weight: 32, minimum: 120)) }
        columns.append(.init(tr("State"), weight: 12, minimum: 92))
        columns.append(.init(tr("Process") + " · PID", weight: 24, minimum: 112))
        return RecordGrid(columns: columns)
    }

    private func socket(_ item: SocketRow, grid: RecordGrid) -> some View {
        let process = item.owners.joined(separator: ", ")
        return Button {
            model.inspect(vm.inspect(item))
        } label: {
            grid.row {
                Text(item.transport).font(.rowTitle).foregroundStyle(Palette.accent)
                Text(item.local).font(.codeText).help(item.local)
                if !item.listener { Text(item.peer).font(.codeText).help(item.peer) }
                Text(item.state).foregroundStyle(Palette.muted).help(item.state)
                Text(process.isEmpty ? "—" : process).help(process)
            }.truncationMode(.middle).recordInsets().contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct NetworkToolbar: View {
    @Environment(Workspace.self) private var model
    @Bindable var vm: NetworkViewModel

    var body: some View {
        PanelToolbar {
            PanelTabs(.primary, selection: $vm.section, values: NetworkTab.allCases) { tab in
                switch tab {
                case .interfaces: tr("Interfaces")
                case .ports: tr("Ports")
                case .connections: tr("Connections")
                case .traffic: tr("Traffic")
                case .speed: "iperf3"
                case .firewall: "UFW"
                }
            }
        } trailing: {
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
                    case .speed, .traffic: EmptyView()
                    }
                }
            }.frame(minWidth: 112, maxWidth: 255)
        }
    }
}
