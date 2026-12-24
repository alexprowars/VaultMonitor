import SwiftUI
import SwiftData

struct ServersView: View {
    @Environment(Workspace.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \SavedServer.name) private var servers: [SavedServer]
    @Query private var keys: [SSHKey]
    @Bindable var vm: ServersViewModel
    @State private var deletion: SavedServer?
    @State private var showKeys = false

    var body: some View {
        let saved = vm.filtered(servers)
        let empty = servers.isEmpty
        VStack(alignment: .leading, spacing: Spacing.panel) {
            PanelToolbar {
                SearchBox(query: $vm.query, hint: tr("Search by name or address")).frame(minWidth: 180, maxWidth: 350)
            } trailing: {
                Button { showKeys = true } label: { Label(tr("SSH Keys"), systemImage: "key") }
                    .buttonStyle(ActionStyle()).fixedSize().keyboardShortcut("k", modifiers: [.command, .shift])
                CreateButton(tr("Add Server")) { model.editor = Server() }
            }
            if empty {
                EmptyMessage(icon: "server.rack", title: tr("No servers"),
                             detail: tr("Add a server by SSH alias, hostname or IP address.")).panel()
            } else {
                ServerList(profiles: saved, keys: keys, onDelete: { deletion = $0 })
            }
        }
        .sheet(isPresented: $showKeys) { KeyLibrary() }
        .alert(tr("Delete the “\(deletion?.name ?? "")” profile?"), isPresented: .init(get: { deletion != nil },
                                                                                 set: { if !$0 { deletion = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Delete"), role: .destructive) {
                guard let deletion, servers.contains(where: { $0.id == deletion.id }),
                      model.session?.server.id != deletion.id, model.connector.connecting?.id != deletion.id else { return }
                do { try vm.remove(deletion, from: context) }
                catch { model.error = error.localizedDescription }
            }
        } message: { Text(tr("Your login key and the data on the server will be kept.")) }
    }
}

/// The welcome picker and profile manager share the same identity, key and
/// connection state. Only the manager exposes profile mutations.
struct ServerList: View {
    let profiles: [SavedServer]
    let keys: [SSHKey]
    var onDelete: ((SavedServer) -> Void)? = nil
    @Environment(Workspace.self) private var model

    static func grid(managing: Bool) -> RecordGrid {
        RecordGrid(columns: [
            .init(tr("Server"), weight: 67, minimum: 176),
            .init(tr("Authentication"), weight: 33, minimum: 108)
        ], actionsWidth: LayoutMetrics.rowActionsWidth(managing ? 4 : 1))
    }

    var body: some View {
        let grid = Self.grid(managing: onDelete != nil)
        RecordList(rows: profiles, error: nil, loading: false, filtered: true, header: { grid.header }) { profile in
            let server = profile.value
            let live = model.session?.server.id == server.id
            let pending = model.connector.connecting?.id == server.id
            let key = keys.first { $0.id == server.keyID }
            let method = key?.name ?? (server.keyID == nil ? tr("macOS SSH") : tr("Key unavailable"))
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "server.rack", color: live ? Palette.green : Palette.accent)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        HStack(spacing: Spacing.small) {
                            Text(server.name).font(.rowTitle).help(server.name)
                            if server.readOnly { Image(systemName: "lock").help(tr("Read-only connection")) }
                            if live { StatusDot(color: Palette.green).accessibilityLabel(tr("Connected")) }
                        }
                        Text(server.address).font(.codeDetail).foregroundStyle(Palette.muted)
                            .truncationMode(.middle).textSelection(.enabled).help(server.address)
                    }
                }
                Label(method, systemImage: "key").foregroundStyle(Palette.muted).help(method)
            } commands: {
                HStack(spacing: Spacing.tight) {
                    if let onDelete {
                        if live {
                            MoreMenu(subject: server.name) { ServerUtilitiesMenu() }
                        } else if pending {
                            ProgressView().controlSize(.small).frame(width: LayoutMetrics.rowActionSize)
                        }
                        IconButton("pencil", tr("Edit"), subject: server.name) { model.editor = server }
                            .disabled(live || pending)
                        IconButton("trash", tr("Delete Profile"), subject: server.name) { onDelete(profile) }
                            .disabled(live || pending)
                    }
                    if live {
                        IconButton("power", tr("Disconnect"), subject: server.name) { model.requestDisconnect() }
                    } else if pending {
                        IconButton("xmark.circle", tr("Cancel"), subject: server.name) { model.shutdown() }
                    } else {
                        IconButton("arrow.right.circle", tr("Connect"), subject: server.name) {
                            model.request(server, encrypted: key?.encrypted == true)
                        }.disabled(model.connector.connecting != nil)
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }.recordInsets(.detail)
        }
    }
}
