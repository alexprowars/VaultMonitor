import SwiftUI

struct VMInspector: View {
    let connection: SSHSession
    let id: String
    @Environment(Workspace.self) private var model
    @State private var addresses = Feed<[String]>()
    private var vm: VMViewModel { model.sections.vm }

    var body: some View {
        if let guest = vm.feed.value?.machines.first(where: { $0.id == id }), vm.feed.error == nil {
            HStack {
                Glyph(name: "desktopcomputer", color: Palette.symbol)
                VStack(alignment: .leading) {
                    Text(guest.name).font(.dialogTitle).textSelection(.enabled)
                    StateLabel(guest.displayStatus)
                }
                Spacer()
                VMSSHButton(guest: guest)
                IconButton("sidebar.right", tr("Hide Inspector")) { model.inspectorVisible = false }
            }
            VStack(spacing: 0) {
                field("UUID", id)
                field(tr("Resources"), guest.allocation)
                field(tr("Autostart"), guest.auto ? tr("Enabled") : tr("Disabled"))
                field(tr("Networks"), guest.networks.joined(separator: ", "))
                if guest.active {
                    field("IP", addresses.value?.joined(separator: "\n") ?? "—")
                        .task(id: guest.stamp + model.refreshID.uuidString) {
                            addresses.reset()
                            await addresses.poll(every: 30) {
                                try await VMRequest(.addresses, guest).send(connection, as: [String].self)
                            }
                        }
                }
                ForEach(guest.disks) { drive in field(drive.device, drive.path) }
            }
            Button {
                vm.navigate(to: .agent, guestID: guest.id)
            } label: {
                HStack {
                    Text("QEMU Guest Agent")
                    Spacer()
                    StateLabel(guest.agentDisplayStatus)
                    Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if guest.active { VMPlots(points: vm.history[id] ?? [], expanded: true) }
            HStack {
                ForEach(guest.power) { op in
                    IconButton(op.symbol, op.title) { model.propose { try vm.rowChange(VMRequest(op, guest)) } }
                        .disabled(model.changing || vm.diskBusy || vm.feed.value?.writable != true)
                }
                Spacer()
                IconButton("gearshape", tr("VM settings")) { vm.navigate(to: .processor, guestID: guest.id) }
                IconButton("chart.xyaxis.line", tr("Monitoring")) { vm.navigate(to: .monitoring, guestID: guest.id) }
                Button(tr("Console")) { vm.navigate(to: .console, guestID: guest.id) }
                    .buttonStyle(ActionStyle(primary: true))
            }
        } else { PanelMessage(message: vm.feed.error ?? tr("No entries")) }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                Text(label).foregroundStyle(Palette.muted).frame(width: 84, alignment: .leading)
                Text(value.isEmpty ? "—" : value).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, Spacing.small)
        }
    }
}
