import SwiftUI

struct SambaConnectionsView: View {
    let connection: SSHSession
    let info: SambaInventory
    @Bindable var vm: SambaConnectionsViewModel
    @Environment(Workspace.self) private var model

    var body: some View {
        let rows = vm.visible
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Spacer()
                if vm.feed.loading { ProgressView().controlSize(.small) }
                if vm.feed.error == nil {
                    Text(tr("Active connections") + " · \(rows.count)").monospacedDigit()
                }
            }
            if vm.feed.value?.isEmpty == true && vm.feed.error == nil {
                EmptyMessage(icon: "network", title: tr("No active SMB connections"),
                             detail: tr("Connections appear here when a client connects to Samba.")).panel()
            } else {
                let selected = model.inspectorVisible ? model.inspection?.id : nil
                let grid = RecordGrid(columns: [
                    .init(tr("Client"), weight: 39, minimum: 144),
                    .init(tr("Share"), weight: 32, minimum: 106),
                    .init(tr("Security"), weight: 29, minimum: 134)
                ], actionsWidth: LayoutMetrics.rowActionSize)
                RecordList(rows: rows, error: vm.feed.error, loading: vm.feed.loading,
                           filtered: !vm.query.isEmpty, selected: selected, header: { grid.header }) { item in
                    row(item, grid: grid)
                }
            }
            Text(tr("Refreshes every 5 seconds. Select a connection to inspect open files, locks and access rules."))
                .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: model.refreshID) {
            await vm.monitor(on: connection, info: info, revision: model.refreshID)
        }
        .id(info.revision)
    }

    private func row(_ item: SMBConnection, grid: RecordGrid) -> some View {
        grid.row(open: {
            let inventory = model.sections.samba.inventory
            model.inspect(.record(item, title: item.title, symbol: "network", in: vm.feed,
                                  missing: { tr("Disconnected") }) { [weak inventory] row in
                guard let inventory, inventory.error == nil, let info = inventory.value else {
                    return [(tr("Status"), inventory?.error ?? tr("Unavailable"))]
                }
                return row.details(in: info)
            })
        }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: "desktopcomputer", size: 34)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.user.isEmpty ? "—" : item.user).font(.rowTitle)
                    Text(item.endpoint).font(.detailText).help(item.endpoint).foregroundStyle(Palette.muted)
                    Text(item.connectedAt).font(.detailText).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(item.share.isEmpty ? tr("Session") : item.share).font(.rowTitle)
                HStack(spacing: Spacing.row) {
                    Label(String(item.files.count), systemImage: "doc").help(tr("Open files"))
                    Label(String(item.locks.count), systemImage: "lock.doc").help(tr("Byte-range locks"))
                    if item.incomplete {
                        Image(systemName: "info.circle")
                            .help(tr("Some files or locks could not be listed for this connection."))
                    }
                }.foregroundStyle(Palette.muted)
                Text(item.dialect).font(.detailText).foregroundStyle(Palette.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Label(item.encryption.label, systemImage: item.encryption.degree == "none" ? "lock.open" : "lock")
                    .help(tr("SMB encryption") + " · " + item.encryption.label)
                Label(item.signing.label, systemImage: "signature")
                    .help(tr("SMB signing") + " · " + item.signing.label)
            }.font(.detailText).foregroundStyle(Palette.muted)
        } commands: {
            IconButton("eject", item.canDisconnect ? tr("Disconnect") : tr("This connection cannot be disconnected individually.")) {
                model.propose { try vm.disconnect(item) }
            }.disabled(!item.canDisconnect || model.changing)
        }
        .truncationMode(.middle).recordInsets(.multiline)
    }
}
