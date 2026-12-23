import SwiftUI

struct SambaUsersView: View {
    let connection: SSHSession
    let info: SambaInventory
    @Environment(Workspace.self) private var model
    let vm: SambaViewModel
    @Binding var creating: Bool
    @State private var editing: SambaUser?

    var body: some View {
        VStack(spacing: Spacing.row) {
            let rows = vm.users(in: info)
            let grid = RecordGrid.nameAndStatus(tr("User"), actionsWidth: LayoutMetrics.rowActionsWidth(2))
            RecordList(rows: rows, error: info.users == nil ? tr("Cannot read pdbedit. Check Samba tools and SSH privileges.") : nil,
                       loading: false, filtered: !vm.userQuery.isEmpty, header: { grid.header }) { user in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "person.fill", color: user.locked ? Palette.muted : Palette.accent)
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(user.name).font(.rowTitle).help(user.name)
                            let detail = user.uid < 0 ? tr("The system account is missing.") :
                                (["UID \(user.uid)"] + user.groups).joined(separator: " · ")
                            Text(detail).font(.detailText).foregroundStyle(Palette.muted).help(detail)
                        }
                    }
                    StateLabel(user.locked ? .init(tr("Locked"), .warning) : .enabled(true))
                } commands: {
                    HStack(spacing: Spacing.tight) {
                        IconButton("key", tr("Change password"), subject: user.name) { editing = user }
                        IconButton(user.locked ? "lock.open" : "lock", user.locked ? tr("Unlock") : tr("Lock"),
                                   subject: user.name) {
                            model.propose { try vm.toggleLock(user) }
                        }
                    }.disabled(user.uid <= 0 || model.changing)
                }.recordInsets(.detail)
            }
            Text(tr("Samba uses a system account and its groups. Reconnect SMB clients after membership changes."))
                .foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $creating) { SambaPassword(connection: connection, vm: vm, account: nil) }
        .sheet(item: $editing) { SambaPassword(connection: connection, vm: vm, account: $0) }
    }
}

private struct SambaPassword: View {
    let connection: SSHSession
    let vm: SambaViewModel
    let account: SambaUser?
    @State private var user = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var pending: RemoteChange?
    @State private var issue: String?
    private var title: String { account == nil ? tr("Add Samba user") : tr("Change password") }

    var body: some View {
        EditorSheet(title: title, symbol: "person.badge.key", context: connection.server.name,
                    width: LayoutMetrics.promptWidth, height: 402,
                    dirty: !password.isEmpty || !repeated.isEmpty || !user.isEmpty, message: issue) {
            if let account { Text(account.name).fontWeight(.semibold) }
            else if let info = vm.inventory.value {
                Picker(tr("System account"), selection: $user) {
                    Text(tr("Select a user")).tag("")
                    ForEach(info.system.filter { name in !(info.users ?? []).contains(where: { $0.name == name }) }, id: \.self) {
                        Text($0).tag($0)
                    }
                }
            }
            Field(label: tr("Password")) { SecureField(tr("Password"), text: $password).formField() }
            Field(label: tr("Repeat password")) { SecureField(tr("Repeat password"), text: $repeated).formField() }
            Text(tr("Only Samba sign-in is affected.")).foregroundStyle(Palette.muted)
        } actions: {
            Button(tr("Save")) {
                do {
                    guard password == repeated else { throw Failure(tr("The passwords do not match.")) }
                    guard password.utf8.count <= 255 && !password.contains(where: \.isNewline) && !password.utf8.contains(0) else {
                        throw Failure(tr("Use a single-line password up to 255 bytes."))
                    }
                    pending = try vm.setPassword(password, for: account, name: user)
                } catch { issue = error.localizedDescription }
            }.buttonStyle(ActionStyle(primary: true)).disabled((user.isEmpty && account == nil) || password.isEmpty || repeated.isEmpty)
        }.modifier(ConfirmSheetAction(action: $pending, connection: connection))
            .onDisappear { password = ""; repeated = ""; pending = nil }
    }
}
