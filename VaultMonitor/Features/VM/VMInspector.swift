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
                    StateLabel(text: guest.status, color: guest.running ? Palette.green : Palette.muted)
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
                vm.selected = guest.id
                vm.section = .agent
            } label: {
                HStack {
                    Text("QEMU Guest Agent")
                    Spacer()
                    StateLabel(text: guest.agentStatus, color: guest.running && guest.guestAgent == true ? Palette.green : Palette.muted)
                    Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if guest.active { VMPlots(points: vm.history[id] ?? [], expanded: true) }
            HStack {
                ForEach(guest.power) { op in
                    IconButton(op.symbol, op.title) { model.propose { try VMRequest(op, guest).change() } }
                }
                Spacer()
                IconButton("slider.horizontal.3", tr("VM resources")) { vm.open(.edit, guest: guest) }
                    .disabled(!guest.persistent)
                IconButton("chart.xyaxis.line", tr("Monitoring")) { vm.selected = guest.id; vm.section = .monitoring }
                Button(tr("Console")) { vm.selected = guest.id; vm.section = .console }
                    .buttonStyle(ActionStyle(primary: true))
            }.disabled(model.changing || vm.diskBusy || vm.feed.value?.writable != true)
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
