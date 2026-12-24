import SwiftUI
import SwiftData

struct ServerEditor: View {
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var servers: [SavedServer]
    @Query(sort: \SSHKey.name) private var keys: [SSHKey]
    private let original: Server
    @State private var issue: Server.Issue?
    @State private var draft: Server
    @State private var port: String
    @State private var imported: Bool
    @State private var importing = false
    @State private var error: String?
    @State private var newKeyEncrypted = false
    @FocusState private var addressFocused: Bool

    init(server: Server) {
        original = server
        _draft = State(initialValue: server)
        _port = State(initialValue: server.port.map(String.init) ?? "")
        _imported = State(initialValue: server.keyID != nil)
    }

    private var dirty: Bool {
        draft != original || port != (original.port.map(String.init) ?? "") || imported != (original.keyID != nil)
    }

    var body: some View {
        let editing = servers.contains { $0.id == draft.id }
        EditorSheet(title: editing ? tr("Edit Server") : tr("New Server"), symbol: "server.rack",
                    context: editing ? original.address : tr("SSH connection"),
                    width: LayoutMetrics.formWidth, height: 492, dirty: dirty, message: error) {
            HStack(alignment: .top, spacing: Spacing.row) {
                Field(label: tr("Address")) {
                    TextField(imported ? "server.example.com" : tr("vault or user@host"), text: $draft.host)
                        .formField().focused($addressFocused).formTarget(.host, issue)
                }
                Field(label: tr("Port")) {
                    TextField(imported ? "22" : tr("Auto"), text: $port).formField().formTarget(.port, issue)
                }.frame(width: 106)
            }
            HStack(alignment: .top, spacing: Spacing.row) {
                Field(label: tr("Name")) {
                    TextField(tr("Defaults to the hostname"), text: $draft.name).formField().formTarget(.name, issue)
                }
                Field(label: tr("User")) {
                    TextField(imported ? "ops" : tr("Automatic"), text: $draft.user).formField().formTarget(.user, issue)
                }
            }
            Hairline()
            Toggle(tr("Read-only connection"), isOn: $draft.readOnly).toggleStyle(.checkbox)
            Text(tr("Disables server changes, uploads and interactive consoles in VaultMonitor. SSH account permissions stay unchanged."))
                .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Toggle(tr("Use a key stored in VaultMonitor"), isOn: $imported).toggleStyle(.checkbox)
            if imported {
                Field(label: tr("SSH key")) {
                    HStack(alignment: .top, spacing: Spacing.compact) {
                        FieldMenu(label: tr("SSH key"), selection: $draft.keyID, values: [nil] + keys.map { $0.id }) { id in
                            keys.first { $0.id == id }?.name ?? tr("Select an SSH key")
                        }.disabled(keys.isEmpty).formTarget(.key, issue)
                        Button(tr("Import…")) { importing = true }.buttonStyle(ActionStyle()).fieldControl()
                    }
                }
            } else {
                Text(tr("macOS SSH chooses a key using ~/.ssh/config or ssh-agent. To use an alias, enter it in Address."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            Button(tr("Save")) { save(connect: false) }.buttonStyle(ActionStyle())
            Button(tr("Save and Connect")) { save(connect: true) }
                .keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary: true))
                .disabled(model.connector.connecting != nil)
        }
        .onChange(of: draft) { issue = nil; error = nil }
        .onChange(of: imported) { issue = nil; error = nil }
        .onChange(of: port) { issue = nil; error = nil }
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
        } catch let problem as Server.Issue { issue = problem }
        catch { self.error = error.localizedDescription }
    }
}
