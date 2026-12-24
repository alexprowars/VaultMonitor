import SwiftUI

struct SQLView: View {
    let connection: SSHSession
    private var postgres: Bool { vm.postgres }
    @Environment(Workspace.self) private var model
    @Bindable var vm: SQLViewModel
    @State private var pending: RemoteChange?
    @State private var problem: SQLIssue?
    @Binding var password: String
    @State private var dump: DumpTarget?
    @State private var permissions: SQLRecord?
    @State private var navigation = DraftNavigation()
    private var dirty: Bool { vm.hasDraft || !password.isEmpty }
    private var users: Bool { vm.users }
    private var offline: Bool { vm.rows.error != nil }

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(section: navigation.selection($vm.section, dirty: dirty),
                          titles: [tr("Databases"), postgres ? tr("Roles") : tr("Users")])
            } trailing: {
                SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 170, maxWidth: 225)
                    .disabled(offline)
                if vm.selected.isEmpty {
                    if vm.adding {
                        DraftCancel(dirty: dirty, onCancel: reset).fixedSize()
                    } else {
                        CreateButton(tr("Create")) { vm.adding = true }.disabled(offline)
                    }
                }
            }
            .disabled(vm.adding && model.changing)
            if !vm.selected.isEmpty {
                HStack {
                    IconButton("chevron.left", tr("Databases")) { vm.selected = ""; vm.query = "" }
                    Text(vm.selected).font(.groupHeading)
                    Text(tr("Tables")).foregroundStyle(Palette.muted)
                    Spacer()
                }
            } else if vm.adding { form }
            else if !offline {
                HStack(spacing: Spacing.control) {
                    if vm.rows.value != nil {
                        StateLabel(.init(tr("Connected"), .active)).font(.detailLabel)
                    }
                    Text(postgres ? tr("Uses psql and the PostgreSQL connection settings of the SSH user.") : tr("Uses the MySQL or MariaDB client and credentials configured for the SSH user."))
                        .font(.detailText).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let message = vm.rows.error {
                DatabaseFailureView(monitor: vm, connection: connection, message: message)
            } else {
                let grid = recordGrid
                RecordList(rows: vm.filtered, error: vm.rows.error, loading: vm.rows.loading,
                           filtered: !vm.query.isEmpty, header: { grid.header }) { row in
                    record(row, grid: grid)
                }
            }
        }
        .task(id: "\(vm.section)·\(vm.selected)·\(model.refreshID)·\(Localization.shared.selection.resolved.id)") {
            await vm.monitorListing(on: connection, revision: model.refreshID)
        }
        .sheet(item: $dump) { DatabaseDumps(target: $0, connection: connection) }
        .sheet(item: $permissions) { SQLAccessSheet(connection: connection, postgres: postgres, account: $0) }
        .confirmDiscard(navigation)
        .onChange(of: vm.section) { reset(); vm.query = ""; vm.selected = "" }
        .onDisappear {
            if !password.isEmpty { vm.reenterPassword = true }
            password = ""
            pending = nil
        }
    }

    private func reset() {
        vm.clearDraft()
        password = ""
        problem = nil
    }

    private var form: some View {
        let title = users ? (postgres ? tr("Create role") : tr("Create user")) : tr("Create database")
        return InlineForm(title: title, message: problem?.message) {
            HStack(alignment: .fieldCenter, spacing: Spacing.control) {
                Field(label: tr("Name"), required: true) {
                    TextField(tr("Name"), text: $vm.name).formField().formTarget(.name, problem)
                }
                if users {
                    if !postgres {
                        Field(label: tr("Host"), required: true) {
                            TextField("localhost", text: $vm.host).formField().formTarget(.host, problem)
                        }
                    }
                    Field(label: tr("Password"), required: true) {
                        SecureField(tr("Password"), text: $password).formField().formTarget(.password, problem)
                    }
                }
                CreateButton(tr("Create")) {
                    do {
                        pending = try vm.create(password: password)
                        problem = nil
                        vm.reenterPassword = users
                        password = ""
                    } catch let invalid as SQLIssue { problem = invalid }
                    catch { model.error = error.localizedDescription }
                }.fieldControl().disabled(offline || model.changing || (vm.reenterPassword && password.isEmpty))
            }
            if vm.reenterPassword && password.isEmpty && pending == nil {
                Text(tr("Re-enter the password to retry.")).font(.detailText).foregroundStyle(Palette.muted)
            } else if users && !postgres {
                Text(tr("New accounts start without database privileges.")).font(.detailText).foregroundStyle(Palette.muted)
            }
        }
        .onChange(of: vm.name) { revalidate(.name) }
        .onChange(of: vm.host) { revalidate(.host) }
        .onChange(of: password) { revalidate(.password) }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection, dismissOnSuccess: false) { _ in
            reset()
        })
    }

    private func revalidate(_ input: SQLInput) {
        guard problem?.target == input else { return }
        problem = problem?.rechecked { _ = try vm.create(password: password) }
    }

    private var recordGrid: RecordGrid {
        let table = !vm.selected.isEmpty
        var columns: [RecordGrid.Column] = [
            .init(tr("Name"), weight: 60, minimum: 142),
            .init(tr("Details"), weight: 30, minimum: 135, numeric: !users && (!postgres || table))
        ]
        if !users { columns.append(.init(tr("Size"), weight: 10, minimum: 84, numeric: true)) }
        return RecordGrid(columns: columns, actionsWidth: table ? 0 : users ? 60 : 92)
    }

    private func record(_ row: SQLRecord, grid: RecordGrid) -> some View {
        let table = !vm.selected.isEmpty
        return grid.row {
            HStack(spacing: Spacing.small) {
                Glyph(name: users ? "person" : table ? "tablecells" : "cylinder")
                Text(row.title).font(.rowTitle).truncationMode(.middle).help(row.title).textSelection(.enabled)
            }
            Group {
                if postgres {
                    Text(users ? row.detail : (table ? tr("Estimated rows") : tr("Owner")) + " · " + row.detail)
                } else { Text(users || table ? row.detail : tr("Tables") + " · " + row.detail) }
            }.foregroundStyle(Palette.muted).help(row.detail)
            if !users { Text(row.size.map(Format.bytes) ?? "—") }
        } commands: {
            HStack(spacing: Spacing.tight) {
                if users {
                    IconButton("person.badge.key.fill", tr("Privileges"), subject: row.title) { permissions = row }
                        .disabled(row.protected || model.changing)
                } else {
                    IconButton("externaldrive", tr("Database dumps"), subject: row.title) {
                        dump = DumpTarget(engine: postgres ? .postgres : .mysql, target: row.name)
                    }.disabled(row.protected || model.changing)
                    IconButton("tablecells", tr("Tables"), subject: row.title) {
                        navigation.request(dirty: dirty) {
                            reset()
                            vm.query = ""
                            vm.selected = row.name
                        }
                    }
                        .disabled((!postgres && row.protected) || (vm.adding && model.changing))
                }
                IconButton("trash", tr("Delete"), subject: row.title) {
                    model.propose { try vm.remove(row) }
                }.disabled(row.protected || model.changing)
            }
        }.recordInsets()
    }
}
