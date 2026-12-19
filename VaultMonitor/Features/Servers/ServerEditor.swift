import SwiftUI
import SwiftData

struct ServerEditor: View {
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var servers: [SavedServer]
    @Query(sort: \SSHKey.name) private var keys: [SSHKey]
    @State private var draft: Server
    @State private var port: String
    @State private var imported: Bool
    @State private var importing = false
    @State private var error: String?
    @State private var newKeyEncrypted = false
    @FocusState private var addressFocused: Bool

    init(server: Server) {
        _draft = State(initialValue: server)
        _port = State(initialValue: server.port.map(String.init) ?? "")
        _imported = State(initialValue: server.keyID != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "server.rack")
                Text(servers.contains { $0.id == draft.id } ? tr("Edit Server") : tr("New Server")).font(.dialogTitle)
            }
            Field(label: tr("Address")) {
                TextField(imported ? "debian.example.com" : tr("vault or user@host"), text: $draft.host)
                    .formField().focused($addressFocused)
            }
            Field(label: tr("Name")) {
                TextField(tr("Defaults to the hostname"), text: $draft.name).formField()
            }
            HStack(spacing: Spacing.row) {
                Field(label: tr("User")) {
                    TextField(imported ? "debian" : tr("Automatic"), text: $draft.user).formField()
                }
                Field(label: tr("Port")) {
                    TextField(imported ? "22" : tr("Auto"), text: $port).formField()
                }.frame(width: 90)
            }
            VStack(alignment: .leading, spacing: Spacing.control) {
                Toggle(tr("Use a key stored in VaultMonitor"), isOn: $imported).toggleStyle(.checkbox)
                if !imported {
                    Text(tr("macOS SSH chooses a key using ~/.ssh/config or ssh-agent. To use an alias, enter it in Address."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if imported {
                HStack {
                    Picker(tr("Key"), selection: $draft.keyID) {
                        Text(tr("Select an SSH key")).tag(nil as UUID?)
                        ForEach(keys) { key in Text(key.name).tag(Optional(key.id)) }
                    }.labelsHidden().disabled(keys.isEmpty)
                    Button(tr("Import…")) { importing = true }.buttonStyle(ActionStyle())
                }
            }
            if let error { Notice(text: error) }
            Divider()
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Spacer()
                Button(tr("Save")) { save(connect: false) }.buttonStyle(ActionStyle())
                Button(tr("Save and Connect")) { save(connect: true) }
                    .keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary: true))
                    .disabled(model.connector.connecting != nil)
            }
        }
        .sheetBody(width: 530)
        .onAppear { addressFocused = true }
        .sheet(isPresented: $importing) {
            ImportKeyView { key in draft.keyID = key.id; newKeyEncrypted = key.encrypted }
        }
    }

    private func save(connect: Bool) {
        do {
            let server = try model.servers.save(draft, port: port, imported: imported, profiles: servers, in: context)
            let encrypted = imported && (keys.first { $0.id == server.keyID }?.encrypted ?? newKeyEncrypted)
            dismiss()
            if connect { model.request(server, encrypted: encrypted) } else { model.page = .servers }
        } catch { self.error = error.localizedDescription }
    }
}
