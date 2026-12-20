import SwiftUI

struct SambaUsersView: View {
    let connection: SSHSession
    let info: SambaInventory
    @Environment(Workspace.self) private var model
    @Bindable var vm: SambaViewModel
    @State private var editing: SambaUser?
    @State private var creating = false

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                Picker(tr("Category"), selection: $vm.accounts) {
                    Text("Samba").tag(false)
                    Text(tr("System users and groups")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if !vm.accounts {
                    SearchBox(query: $vm.userQuery, hint: tr("Users and groups")).frame(maxWidth: 220)
                    Button(tr("Add Samba user")) { creating = true }
                        .buttonStyle(ActionStyle(primary: true)).disabled(info.users == nil || model.changing)
                }
            }
            if vm.accounts { UsersView(connection: connection, vm: model.sections.sambaGroups) }
            else {
                let rows = vm.users(in: info)
                RecordList(rows: rows, error: info.users == nil ? tr("Cannot read pdbedit. Check Samba tools and SSH privileges.") : nil,
                           loading: false) { user in
                    HStack(spacing: Spacing.row) {
                        Glyph(name: "person.fill", color: user.locked ? Palette.muted : Palette.accent, size: 33)
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(user.name).fontWeight(.semibold)
                            Text(user.uid < 0 ? tr("The system account is missing.") : "UID \(user.uid)  ·  " + user.groups.joined(separator: ", "))
                                .foregroundStyle(Palette.muted).lineLimit(1)
                        }
                        Spacer()
                        StateLabel(text: user.locked ? tr("Locked") : tr("Enabled"), color: user.locked ? Palette.amber : Palette.green)
                        Button(tr("Change password")) { editing = user }.buttonStyle(ActionStyle())
                            .disabled(user.uid <= 0 || model.changing)
                        Button(user.locked ? tr("Unlock") : tr("Lock")) {
                            model.propose {
                                try SambaRequest(action: user.locked ? "unlock" : "lock", user: user.name)
                                    .change(user.locked ? tr("Unlock Samba account?") : tr("Lock Samba account?"),
                                            user.name + "\n" + tr("Only Samba sign-in is affected."), destructive: !user.locked)
                            }
                        }.buttonStyle(ActionStyle(destructive: !user.locked)).disabled(user.uid <= 0 || model.changing)
                    }.padding(13)
                }
                Text(tr("Samba uses a system account and its groups. Reconnect SMB clients after membership changes."))
                    .foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $creating) { SambaPassword(connection: connection, info: info, account: nil) }
        .sheet(item: $editing) { SambaPassword(connection: connection, info: info, account: $0) }
    }
}

private struct SambaPassword: View {
    let connection: SSHSession
    let info: SambaInventory
    let account: SambaUser?
    @State private var user = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var pending: RemoteChange?
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss
    private var title: String { account == nil ? tr("Add Samba user") : tr("Change password") }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(title, systemImage: "person.badge.key").font(.dialogTitle)
            if let account { Text(account.name).fontWeight(.semibold) }
            else {
                Picker(tr("System account"), selection: $user) {
                    Text(tr("Select a user")).tag("")
                    ForEach(info.system.filter { name in !(info.users ?? []).contains(where: { $0.name == name }) }, id: \.self) {
                        Text($0).tag($0)
                    }
                }
            }
            SecureField(tr("Password"), text: $password).formField()
            SecureField(tr("Repeat password"), text: $repeated).formField()
            Text(tr("Only Samba sign-in is affected.")).foregroundStyle(Palette.muted)
            if let issue { Notice(text: issue) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle())
                Button(tr("Save")) {
                    let name = account?.name ?? user
                    do {
                        guard password == repeated else { throw Failure(tr("The passwords do not match.")) }
                        guard password.utf8.count <= 255 && !password.contains(where: \.isNewline) && !password.utf8.contains(0) else {
                            throw Failure(tr("Use a single-line password up to 255 bytes."))
                        }
                        pending = try SambaRequest(action: account == nil ? "add" : "password", user: name, password: password)
                            .change(title, name + "\n" + tr("Only Samba sign-in is affected."))
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).disabled((user.isEmpty && account == nil) || password.isEmpty || repeated.isEmpty)
            }
        }.sheetBody().modifier(ConfirmSheetAction(action: $pending, connection: connection))
            .onDisappear { password = ""; repeated = ""; pending = nil }
    }
}
