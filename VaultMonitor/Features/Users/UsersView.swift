import SwiftUI

struct UsersView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var creatingUser = false
    @State private var pending: RemoteChange?
    @Bindable var vm: UsersViewModel
    @State private var navigation = DraftNavigation()
    private var dirty: Bool { vm.creatingGroup && !vm.groupName.isEmpty }

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, selection: navigation.selection($vm.groups, dirty: dirty),
                          titles: (tr("Users"), tr("Groups")), label: tr("Show"))
            } trailing: {
                SearchBox(query: $vm.query, hint: vm.groups ? tr("Group name or GID") : tr("Name or UID"))
                    .frame(minWidth: 185)
                Toggle(tr("Include System"), isOn: $vm.includeSystem).toggleStyle(.checkbox).fixedSize()
                if vm.creatingGroup {
                    DraftCancel(dirty: dirty, onCancel: { vm.creatingGroup = false; vm.groupName = "" })
                } else {
                    CreateButton(vm.groups ? tr("Create Group") : tr("Create User")) {
                        if vm.groups {
                            vm.creatingGroup = true
                            vm.groupName = ""
                        } else { creatingUser = true }
                    }.disabled(vm.records.value == nil || vm.records.error != nil || model.changing)
                }
            }
            .disabled(vm.creatingGroup && model.changing)
            if let data = vm.records.value, vm.records.error == nil {
                if vm.creatingGroup {
                    HStack(alignment: .bottom) {
                        Field(label: tr("New group name")) {
                            TextField(tr("New group name"), text: $vm.groupName).formField()
                        }
                        Button(tr("Create Group")) {
                            do { pending = try vm.change(.createGroup, name: vm.groupName, in: data) }
                            catch { model.error = error.localizedDescription }
                        }.buttonStyle(ActionStyle(primary: true)).fieldControl().disabled(vm.groupName.isEmpty || model.changing)
                    }.modifier(ConfirmSheetAction(action: $pending, connection: connection, dismissOnSuccess: false) { _ in
                        vm.creatingGroup = false
                        vm.groupName = ""
                    })
                }
                if vm.groups {
                    let rows = vm.visibleGroups
                    let grid = RecordGrid(columns: [
                        .init(tr("Group"), weight: 28, minimum: 120),
                        .init("GID", weight: 6, minimum: 64, numeric: true),
                        .init(tr("Members"), weight: 66, minimum: 132)
                    ], actionsWidth: LayoutMetrics.rowActionSize)
                    RecordList(rows: rows, error: nil, loading: false, filtered: !vm.query.isEmpty,
                               selected: model.inspectorVisible ? model.inspection?.id : nil,
                               header: { grid.header }) { item in groupRow(item, data, grid) }
                } else {
                    let rows = vm.visibleUsers
                    let grid = RecordGrid(columns: [
                        .init(tr("User"), weight: 40, minimum: 150),
                        .init(tr("Groups"), weight: 40, minimum: 106),
                        .init(tr("Shell"), weight: 20, minimum: 130)
                    ], actionsWidth: LayoutMetrics.rowActionSize)
                    RecordList(rows: rows, error: nil, loading: false, filtered: !vm.query.isEmpty,
                               selected: model.inspectorVisible ? model.inspection?.id : nil,
                               header: { grid.header }) { item in userRow(item, data, grid) }
                }
                HStack {
                    Label(data.login, systemImage: "person.crop.circle")
                    Spacer()
                    Text(tr("Changes require administrator access on the server."))
                }.font(.detailText).foregroundStyle(Palette.muted)
            } else if let error = vm.records.error { Notice(text: error) }
            else { ProgressView().controlSize(.small) }
        }
        .sheet(isPresented: $creatingUser) { UserCreationSheet(connection: connection, vm: vm) }
        .confirmDiscard(navigation)
        .onChange(of: vm.groups) { vm.query = ""; vm.creatingGroup = false; vm.groupName = ""; model.inspection = nil }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func perform(_ action: Accounts.Action, _ user: String, _ data: Accounts) {
        model.propose { try vm.change(action, name: user, in: data) }
    }

    private func userRow(_ item: UserRecord, _ data: Accounts, _ grid: RecordGrid) -> some View {
        let memberships = data.memberships(item)
        let names = memberships.map(\.id).joined(separator: ", ")
        return grid.row(open: { model.inspect(vm.inspect(item)) }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: "person", color: item.regular ? Palette.accent : Palette.muted)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.id).font(.rowTitle).help(item.id)
                    Text("UID \(String(item.uid)) · \(item.home)").font(.detailText)
                        .foregroundStyle(Palette.muted).truncationMode(.middle).help(item.home)
                }
            }
            Text(names.isEmpty ? "—" : names).help(names)
            Text(item.shell).foregroundStyle(Palette.muted).truncationMode(.middle).help(item.shell)
        } commands: {
            MoreMenu(subject: item.id) {
                Menu(tr("Add to Group")) {
                    ForEach(data.groups.filter { group in !memberships.contains { $0.id == group.id } }) { group in
                        Button(group.id) { perform(.join(group.id), item.id, data) }
                    }
                }
                Menu(tr("Remove from Group")) {
                    ForEach(memberships.filter { $0.gid != item.gid }) { group in
                        Button(group.id) { perform(.leave(group.id), item.id, data) }
                    }
                }.disabled(!memberships.contains { $0.gid != item.gid })
                Divider()
                Button(tr("Delete User"), role: .destructive) { perform(.deleteUser, item.id, data) }
                    .disabled(item.id == data.login)
            }.disabled(!item.regular || model.changing)
        }.recordInsets(.detail).lineLimit(1)
    }

    private func groupRow(_ item: GroupRecord, _ data: Accounts, _ grid: RecordGrid) -> some View {
        let members = data.members(item)
        let names = members.joined(separator: ", ")
        return grid.row(open: { model.inspect(vm.inspect(item)) }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: "person.2", color: item.regular ? Palette.accent : Palette.muted)
                Text(item.id).font(.rowTitle).help(item.id)
            }
            Text(String(item.gid)).foregroundStyle(Palette.muted)
            Text(members.isEmpty ? tr("No members") : names).help(names)
        } commands: {
            IconButton("trash", tr("Delete Group"), subject: item.id) { perform(.deleteGroup, item.id, data) }
                .disabled(!item.regular || !members.isEmpty || model.changing)
        }.recordInsets()
    }
}
