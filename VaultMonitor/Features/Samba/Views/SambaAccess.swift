import SwiftUI

private extension SMBAccess {
    var tint: Color {
        switch self {
        case .read: Palette.blue
        case .write: Palette.green
        case .blocked: Palette.red
        case .unknown: Palette.amber
        }
    }
}

struct SambaMatrix: View {
    let info: SambaInventory
    let check: (SambaShare, String) -> Void
    private var folders: [SambaShare] { info.shares.filter(\.directory) }
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Text(tr("Samba rules only. Select a cell to check the directory permissions."))
                .foregroundStyle(Palette.muted)
            if info.users == nil { Notice(text: tr("Cannot read pdbedit. Check Samba tools and SSH privileges.")) }
            if folders.isEmpty {
                PanelMessage(message: tr("No shared folders")).panel()
            } else {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Spacing.compact) {
                            Text(tr("Samba user")).frame(width: 152, alignment: .leading)
                            ForEach(folders) { share in
                                VStack(spacing: 3) {
                                    Text(share.name)
                                    if !share.forcedIdentity.isEmpty {
                                        Label(share.forcedIdentity, systemImage: "person.fill").font(.caption).foregroundStyle(Palette.muted)
                                    }
                                }.frame(width: 137).lineLimit(1).help(share.path + "\n" + share.forcedIdentity)
                            }
                        }.fontWeight(.semibold).padding(Spacing.control).background(Palette.field)
                        ForEach(info.users ?? []) { user in row(user) }
                        row(nil)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(Spacing.compact).panel()
            }
        }
    }

    private func row(_ user: SambaUser?) -> some View {
        HStack(spacing: Spacing.compact) {
            Text(user?.name ?? tr("Guest")).frame(width: 152, alignment: .leading).lineLimit(1)
            ForEach(folders) { share in
                let result = share.access(user, guestName: info.guest, guestGroups: info.guestGroups ?? [])
                Button { check(share, user?.name ?? "") } label: {
                    Text(result.title).frame(width: 137, height: 29)
                        .foregroundStyle(result.tint).background(result.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help(tr("Check access"))
            }
        }.padding(.horizontal, Spacing.control).padding(.vertical, 5)
    }
}

struct SambaAccessCheck: View {
    let connection: SSHSession
    let info: SambaInventory
    let share: SambaShare
    @State var user: String
    @State private var result = Feed<SMBCheck>()
    @State private var refresh = UUID()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(tr("Check access") + " · " + share.name, systemImage: "person.badge.shield.checkmark").font(.dialogTitle)
            Text(share.path).foregroundStyle(Palette.muted).textSelection(.enabled)
            HStack {
                Picker(tr("Samba user"), selection: $user) {
                    Text(tr("Guest")).tag("")
                    ForEach(info.users ?? []) { Text($0.name).tag($0.name) }
                }
                IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() }
            }
            let account = (info.users ?? []).first { $0.name == user }
            let guest = user.isEmpty || share["guest only"] == "yes"
            let rule = share.access(guest ? account : result.value?.user ?? account, guestName: info.guest,
                                    guestGroups: guest ? result.value?.groups ?? [] : [])
            VStack(alignment: .leading, spacing: Spacing.row) {
                HStack { Text(tr("Samba rules")); Spacer(); StateLabel(text: rule.title, color: rule.tint) }
                if let value = result.value {
                    Divider()
                    Text(tr("System") + " · " + value.identity + (value.primaryGroup.map { " · " + $0 } ?? "")).fontWeight(.medium)
                    if !share.forcedIdentity.isEmpty {
                        Text(share.identityDetails).font(.caption.monospaced()).foregroundStyle(Palette.muted)
                    }
                    HStack(spacing: 20) {
                        permission(tr("Traverse"), value.modes & 1 != 0)
                        permission(tr("Read"), value.modes & 4 != 0)
                        permission(tr("Write"), value.modes & 2 != 0)
                    }
                    Text(value.result(for: rule)).fixedSize(horizontal: false, vertical: true)
                } else if let error = result.error {
                    if case .blocked(let reason) = rule { Text(reason) }
                    Notice(text: error)
                } else { ProgressView().controlSize(.small) }
            }.padding(15).panel()
            if !share["hosts allow"].isEmpty || !share["hosts deny"].isEmpty {
                Notice(text: tr("Client address restrictions apply. Check hosts allow and hosts deny."))
            }
            Text(tr("Local check without SMB login or file creation. Client policies, Windows ACLs and individual files can change the result."))
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.sheetBody(width: 520)
            .task(id: user + refresh.uuidString) {
                result = Feed<SMBCheck>()
                await result.checkAccess(on: connection, info: info, share: share, user: user)
            }
    }

    private func permission(_ title: String, _ ok: Bool) -> some View {
        Label(title, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(ok ? Palette.green : Palette.red)
    }
}

struct SambaACLView: View {
    let connection: SSHSession
    let info: SambaInventory
    let share: SambaShare
    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""
    @State private var mode = "r-x"
    @State private var current = Feed<SMBACL>()
    @State private var issue: String?
    @State private var pending: RemoteChange?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(tr("Directory ACL") + " · " + share.name, systemImage: "person.2.badge.key").font(.dialogTitle)
            Text(share.path).foregroundStyle(Palette.muted)
            ScrollView {
                Text(current.value?.text ?? current.error ?? tr("Loading…"))
                    .font(.codeText).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row)
            }.frame(height: 165).panel(Palette.field)
            HStack {
                TextField(tr("User or @group"), text: $entry).formField()
                SMBPrincipalMenu(info: info) { entry = $0 }
                Picker(tr("Mode"), selection: $mode) {
                    Text("r-x").tag("r-x")
                    Text("rwx").tag("rwx")
                    Text("---").tag("---")
                    Text(tr("Remove entry")).tag("remove")
                }.labelsHidden().frame(width: 155)
            }
            Text(tr("Applies to this directory only. setfacl recalculates the ACL mask and can affect other entries."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let issue { Notice(text: issue) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle())
                Button(tr("Apply")) {
                    do {
                        pending = try SambaRequest(action: "setacl", revision: info.revision, name: share.name,
                                                   user: entry, mode: mode, stamp: current.value?.revision)
                            .change(tr("Change directory ACL?"), share.path + "\n" + entry + " · " + mode, destructive: mode == "---" || mode == "remove")
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).disabled(entry.isEmpty || current.value == nil)
            }
        }.sheetBody(width: 530).modifier(ConfirmSheetAction(action: $pending, connection: connection))
            .task {
                await current.loadACL(on: connection, info: info, share: share)
            }
    }
}
