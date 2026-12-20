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
                SearchBox(query: $vm.query, hint: tr("Client, user, share or file")).frame(maxWidth: 330)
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
                RecordList(rows: rows, error: vm.feed.error, loading: vm.feed.loading) { item in
                    row(item)
                }
            }
            Text(tr("Refreshes every 5 seconds. Select a connection to inspect open files, locks and access rules."))
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: model.refreshID) {
            await vm.monitor(on: connection, info: info, revision: model.refreshID)
        }
        .id(info.revision)
    }

    private func row(_ item: SMBConnection) -> some View {
        let selected = model.inspectorVisible && model.inspection?.id == item.title
        return HStack(spacing: Spacing.row) {
            Button {
                let id = item.id
                model.inspect(.details(item.title, "network", { [feed = vm.feed, info] in
                    if let error = feed.error { return [(tr("Status"), error)] }
                    guard let row = feed.value?.first(where: { $0.id == id }) else {
                        return [(tr("Status"), tr("Disconnected"))]
                    }
                    return row.details(in: info)
                }))
            } label: {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "desktopcomputer", size: 34)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.user.isEmpty ? "—" : item.user).font(.rowTitle)
                        Text(item.endpoint).foregroundStyle(Palette.muted)
                        Text(item.connectedAt).font(.caption).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.share.isEmpty ? tr("Session") : item.share).fontWeight(.medium)
                        HStack(spacing: Spacing.row) {
                            Label(String(item.files.count), systemImage: "doc").help(tr("Open files"))
                            Label(String(item.locks.count), systemImage: "lock.doc").help(tr("Byte-range locks"))
                            if item.incomplete {
                                Image(systemName: "info.circle")
                                    .help(tr("Some files or locks could not be listed for this connection."))
                            }
                        }.foregroundStyle(Palette.muted)
                        Text(item.dialect).font(.caption).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 5) {
                        Label(item.encryption.label, systemImage: item.encryption.degree == "none" ? "lock.open" : "lock")
                            .help(tr("SMB encryption") + " · " + item.encryption.label)
                        Label(item.signing.label, systemImage: "signature")
                            .help(tr("SMB signing") + " · " + item.signing.label)
                    }.font(.caption).foregroundStyle(Palette.muted)
                }.contentShape(Rectangle()).lineLimit(1).truncationMode(.middle)
            }.buttonStyle(.plain)
            IconButton("eject", item.canDisconnect ? tr("Disconnect") : tr("This connection cannot be disconnected individually.")) {
                model.propose { try item.disconnect() }
            }.barControl().disabled(!item.canDisconnect || model.changing)
        }
        .padding(Spacing.row)
        .background(selected ? Palette.accent.opacity(0.13) : Color.clear)
    }
}
