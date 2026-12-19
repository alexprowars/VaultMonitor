import SwiftUI

struct SQLView: View {
    let connection: SSHSession
    private var postgres: Bool { vm.postgres }
    @Environment(Workspace.self) private var model
    @Bindable var vm: SQLViewModel
    @State private var password = ""
    @State private var dump: DumpTarget?
    @State private var permissions: SQLRecord?
    private var users: Bool { vm.users }

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                PanelTabs(section: $vm.section, titles: [tr("Databases"), postgres ? tr("Roles") : tr("Users")])
                Spacer()
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 225)
                if vm.selected.isEmpty {
                    Button(vm.adding ? tr("Cancel") : tr("Create")) { vm.adding.toggle(); reset() }
                        .buttonStyle(ActionStyle(primary: !vm.adding))
                }
            }
            if !vm.selected.isEmpty {
                HStack {
                    IconButton("chevron.left", tr("Databases")) { vm.selected = ""; vm.query = "" }
                    Text(vm.selected).font(.headline)
                    Text(tr("Tables")).foregroundStyle(Palette.muted)
                    Spacer()
                }
            } else if vm.adding { form }
            else {
                Text(postgres ? tr("Uses psql and the PostgreSQL connection settings of the SSH user.") : tr("Uses the MySQL or MariaDB client and credentials configured for the SSH user."))
                    .font(.caption).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            let filtered = vm.filtered
            RecordList(rows: filtered, error: vm.rows.error, loading: vm.rows.loading) { row in
                record(row)
            }.task(id: "\(vm.section)·\(vm.selected)·\(model.refreshID)") {
                await vm.load(on: connection, revision: model.refreshID)
            }
        }
        .sheet(item: $dump) { DatabaseDumps(target: $0, connection: connection) }
        .sheet(item: $permissions) { SQLAccessSheet(connection: connection, postgres: postgres, account: $0) }
        .onChange(of: vm.section) { reset(); vm.adding = false; vm.query = ""; vm.selected = "" }
        .onDisappear { password = "" }
    }

    private func reset() { vm.name = ""; vm.host = "localhost"; password = "" }

    private var form: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            Text(users ? (postgres ? tr("Create role") : tr("Create user")) : tr("Create database")).font(.headline)
            HStack {
                TextField(tr("Name"), text: $vm.name).formField()
                if users {
                    if !postgres { TextField(tr("Host"), text: $vm.host).formField() }
                    SecureField(tr("Password"), text: $password).formField()
                }
                Button(tr("Create")) {
                    model.propose { try vm.create(password: password) }
                    if model.pendingChange != nil { vm.adding = false; reset() }
                }.buttonStyle(ActionStyle(primary: true)).disabled(vm.name.isEmpty || (users && (vm.host.isEmpty || password.isEmpty)) || model.changing)
            }
            if users && !postgres { Text(tr("New accounts start without database privileges.")).foregroundStyle(Palette.muted) }
        }.padding(Spacing.row).panel()
    }

    private func record(_ row: SQLRecord) -> some View {
        let table = !vm.selected.isEmpty
        return HStack(spacing: Spacing.row) {
            Glyph(name: users ? "person" : table ? "tablecells" : "cylinder", size: 33)
            Text(row.title).fontWeight(.semibold).lineLimit(1).textSelection(.enabled)
            Spacer()
            if postgres {
                Text(users ? row.detail : (table ? tr("Estimated rows") : tr("Owner")) + " · " + row.detail)
                    .foregroundStyle(Palette.muted)
            } else { Text(users || table ? row.detail : tr("Tables") + " · " + row.detail).foregroundStyle(Palette.muted) }
            if let bytes = row.size { Text(Format.bytes(bytes)).monospacedDigit().frame(width: 92, alignment: .trailing) }
            if !table {
                if users {
                    IconButton("person.badge.key.fill", tr("Privileges")) { permissions = row }.disabled(row.protected || model.changing)
                } else {
                    IconButton("externaldrive", tr("Database dumps")) {
                        dump = DumpTarget(engine: postgres ? .postgres : .mysql, target: row.name)
                    }.disabled(row.protected || model.changing)
                    IconButton("tablecells", tr("Tables")) { vm.adding = false; vm.query = ""; vm.selected = row.name }
                        .disabled(!postgres && row.protected)
                }
                IconButton("trash", tr("Delete")) {
                    model.propose { try vm.remove(row) }
                }.disabled(row.protected || model.changing)
            }
        }.padding(11)
    }
}
