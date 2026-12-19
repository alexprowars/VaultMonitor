import SwiftUI

struct UsersView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: UsersViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                Picker(tr("Show"), selection: $vm.groups) {
                    Text(tr("Users")).tag(false)
                    Text(tr("Groups")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                SearchBox(query: $vm.query, hint: vm.groups ? tr("Group name or GID") : tr("Name or UID"))
                Toggle(tr("Include System"), isOn: $vm.includeSystem).toggleStyle(.checkbox).fixedSize()
                IconButton("plus", vm.groups ? tr("Create Group") : tr("Create User")) { vm.creating.toggle() }
                    .barControl(selected: vm.creating).disabled(vm.records.value == nil)
            }
            if let data = vm.records.value, vm.records.error == nil {
                if vm.creating {
                    HStack {
                        TextField(vm.groups ? tr("New group name") : tr("New username"), text: $vm.name).formField()
                        Button(tr("Cancel")) { vm.creating = false; vm.name = "" }.buttonStyle(ActionStyle())
                        Button(vm.groups ? tr("Create Group") : tr("Create User")) {
                            perform(vm.groups ? .createGroup : .createUser, vm.name, data)
                            if model.pendingChange != nil { vm.creating = false; vm.name = "" }
                        }.buttonStyle(ActionStyle(primary: true)).disabled(vm.name.isEmpty || model.changing)
                    }
                }
                if vm.groups {
                    let rows = vm.visibleGroups
                    RecordList(rows: rows, error: nil, loading: false) { item in groupRow(item, data) }
                } else {
                    let rows = vm.visibleUsers
                    RecordList(rows: rows, error: nil, loading: false) { item in userRow(item, data) }
                }
                HStack {
                    Label(data.login, systemImage: "person.crop.circle")
                    Spacer()
                    Text(tr("Changes require administrator access on the server."))
                }.font(.detailText).foregroundStyle(Palette.muted)
            } else if let error = vm.records.error { Notice(text: error) }
            else { ProgressView().controlSize(.small) }
        }
        .onChange(of: vm.groups) { vm.query = ""; vm.creating = false; vm.name = ""; model.inspection = nil }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func perform(_ action: Accounts.Action, _ user: String, _ data: Accounts) {
        model.propose { try action.change(name: user, in: data) }
    }

    private func userRow(_ item: UserRecord, _ data: Accounts) -> some View {
        let memberships = data.memberships(item)
        let names = memberships.map(\.id).joined(separator: ", ")
        return HStack {
            Button {
                model.inspect(.details(item.id, "person", { [(tr("Name"), item.fullName), ("UID", String(item.uid)),
                    ("GID", String(item.gid)), (tr("Directory"), item.home), (tr("Shell"), item.shell), (tr("Groups"), names)] }))
            } label: {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "person", color: item.regular ? Palette.blue : Palette.muted, size: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.id).fontWeight(.semibold)
                        Text("UID \(String(item.uid)) · \(item.home)").foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(names).help(names).frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.shell).foregroundStyle(Palette.muted).truncationMode(.head)
                        .frame(width: 135, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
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
            } label: {
                Image(systemName: "ellipsis").frame(width: 30, height: 26).barControl()
            }.barMenu().disabled(!item.regular || model.changing)
        }.padding(.horizontal, Spacing.row).padding(.vertical, 9).lineLimit(1)
    }

    private func groupRow(_ item: GroupRecord, _ data: Accounts) -> some View {
        let members = data.members(item)
        let names = members.joined(separator: ", ")
        return HStack(spacing: Spacing.row) {
            Button {
                model.inspect(.details(item.id, "person.2", { [("GID", String(item.gid)), (tr("Members"), names)] }))
            } label: {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "person.2", color: item.regular ? Palette.blue : Palette.muted, size: 32)
                    Text(item.id).fontWeight(.semibold).frame(width: 144, alignment: .leading)
                    Text("GID \(String(item.gid))").foregroundStyle(Palette.muted).frame(width: 92, alignment: .leading)
                    Text(members.isEmpty ? tr("No members") : names).help(names).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            IconButton("trash", tr("Delete Group")) { perform(.deleteGroup, item.id, data) }
                .disabled(!item.regular || !members.isEmpty || model.changing)
        }.padding(.horizontal, Spacing.row).padding(.vertical, 9).lineLimit(1)
    }
}
