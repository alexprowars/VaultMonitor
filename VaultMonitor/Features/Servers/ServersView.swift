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
            HStack(spacing: Spacing.row) {
                SearchBox(query: $vm.query, hint: tr("Search by name or address")).frame(maxWidth: 350)
                Spacer()
                Button { showKeys = true } label: { Label(tr("SSH Keys"), systemImage: "key") }
                    .buttonStyle(ActionStyle()).keyboardShortcut("k", modifiers: [.command, .shift])
                Button { model.editor = Server() } label: { Label(tr("Add Server"), systemImage: "plus") }
                    .buttonStyle(ActionStyle(primary: true))
            }
            if saved.isEmpty {
                EmptyMessage(icon: "server.rack", title: empty ? tr("No servers") : tr("Server not found"),
                             detail: empty ? tr("Add a server by SSH alias, hostname or IP address.") : tr("Try a different search."))
                    .panel()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.compact) {
                        ForEach(saved) { record in row(record) }
                    }
                }
            }
        }
        .sheet(isPresented: $showKeys) { KeyLibrary() }
        .alert(tr("Delete the “\(deletion?.name ?? "")” profile?"), isPresented: .init(get: { deletion != nil },
                                                                                 set: { if !$0 { deletion = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Delete"), role: .destructive) {
                guard let deletion else { return }
                do { try vm.remove(deletion, from: context) }
                catch { model.error = error.localizedDescription }
            }
        } message: { Text(tr("Your login key and the data on the server will be kept.")) }
    }

    private func row(_ record: SavedServer) -> some View {
        let server = record.value
        let live = model.session?.server.id == server.id
        let pending = model.connector.connecting?.id == server.id
        let key = keys.first { $0.id == server.keyID }
        return HStack(spacing: 15) {
            Glyph(name: "server.rack", color: live ? Palette.green : Palette.accent, size: 38)
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack {
                    Text(server.name).font(.rowTitle).lineLimit(1)
                    if live { StatusDot(color: Palette.green) }
                }
                Text(server.address).font(.codeText)
                    .foregroundStyle(Palette.muted).lineLimit(1).textSelection(.enabled)
            }
            Spacer()
            Label(key?.name ?? (server.keyID == nil ? tr("macOS SSH") : tr("Key unavailable")), systemImage: "key")
                .lineLimit(1).font(.callout).foregroundStyle(Palette.muted).frame(maxWidth: 145, alignment: .leading)
            if live {
                MoreMenu(subject: server.name) { ServerUtilitiesMenu() }
                Button(tr("Disconnect")) { model.requestDisconnect() }.buttonStyle(ActionStyle(destructive: true))
            } else if pending {
                ProgressView().controlSize(.small)
                Button(tr("Cancel")) { model.shutdown() }.buttonStyle(ActionStyle())
            } else {
                Button(tr("Connect")) { model.request(server, encrypted: key?.encrypted == true) }
                    .buttonStyle(ActionStyle(primary: true)).disabled(model.connector.connecting != nil)
            }
            HStack(spacing: 1) {
                IconButton("pencil", tr("Edit")) { model.editor = server }
                IconButton("trash", tr("Delete Profile")) { deletion = record }
            }
            .disabled(live || pending)
            .help(live ? tr("Disconnect from the server first") : tr("Manage profile"))
        }
        .padding(.horizontal, 15).padding(.vertical, Spacing.row).panel()
    }
}
