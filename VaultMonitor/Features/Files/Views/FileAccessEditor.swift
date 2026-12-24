import SwiftUI

struct FileAccessEditor: View {
    let item: FileEntry
    let connection: SSHSession?
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var accounts = Feed<Accounts>()
    @State private var uid = ""
    @State private var gid = ""
    @State private var mode = ""
    @State private var confirm = false
    @State private var submitted = false
    private var bits: UInt32? { mode.count == 3 ? UInt32(mode, radix: 8) : nil }

    var body: some View {
        let dirty = uid != (item.uid.map(String.init) ?? "") || gid != (item.gid.map(String.init) ?? "") || mode != item.permissions
        EditorSheet(title: tr("Owner and permissions"), symbol: "lock",
                    context: (connection?.server.name ?? tr("This Mac")) + " · " + item.path,
                    width: LayoutMetrics.formWidth, height: 465, dirty: dirty) {
            HStack(alignment: .bottom) {
                Field(label: tr("Owner") + " · UID") { number($uid, accounts.value?.users.map { ($0.id,$0.uid) } ?? []) }
                Field(label: tr("Group") + " · GID") { number($gid, accounts.value?.groups.map { ($0.id,$0.gid) } ?? []) }
                Field(label: tr("Mode")) { TextField("644", text: $mode).formField() }.frame(width: 80)
            }
            Grid(alignment: .leading, horizontalSpacing: 30, verticalSpacing: 12) {
                GridRow {
                    Text("")
                    Text(tr("Read")); Text(tr("Write")); Text(tr("Execute"))
                }
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        Text([tr("Owner"), tr("Group"), tr("Others")][row])
                        ForEach(0..<3, id: \.self) { column in
                            let mask = UInt32(1 << (8 - row * 3 - column))
                            Toggle("", isOn: Binding(get: { (bits ?? 0) & mask != 0 }, set: { on in
                                let value = bits ?? 0
                                mode = String(format: "%03o", on ? value | mask : value & ~mask)
                            })).toggleStyle(.checkbox).labelsHidden()
                                .accessibilityLabel([tr("Owner"), tr("Group"), tr("Others")][row] + " · " +
                                                    [tr("Read"), tr("Write"), tr("Execute")][column])
                        }
                    }
                }
            }.padding(Spacing.section).frame(maxWidth: .infinity).panel()
            Text(tr("Applies to the selected item only. Ownership changes may clear special permission bits."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if submitted, let error = model.files.notice { FieldError(message: error) }
        } actions: {
            if model.files.busy { ProgressView().controlSize(.small) }
            Button(tr("Apply")) { confirm = true }.buttonStyle(ActionStyle(primary: true))
                .disabled(bits == nil || UInt32(uid) == nil || UInt32(gid) == nil)
        }.disabled(model.files.busy).interactiveDismissDisabled(model.files.busy || dirty)
            .task {
                uid = item.uid.map(String.init) ?? ""
                gid = item.gid.map(String.init) ?? ""
                mode = item.permissions
                if let connection { await accounts.loadAccounts(on: connection) }
            }
            .alert(tr("Change owner or permissions?"), isPresented: $confirm) {
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Apply")) {
                    guard let owner = UInt32(uid), let group = UInt32(gid), let bits else { return }
                    guard !model.access.locked, connection == nil || connection === model.session else { return }
                    submitted = true
                    model.files.setAccess(item, uid: owner, gid: group, mode: bits, session: connection, access: model.access) { dismiss() }
                }
            } message: { Text(item.path + "\nUID \(uid) · GID \(gid) · \(mode)") }
    }

    private func number(_ value: Binding<String>, _ options: [(String,Int)]) -> some View {
        HStack {
            TextField("ID", text: value).formField().frame(minWidth: 60)
            if !options.isEmpty {
                Menu(options.first { String($0.1) == value.wrappedValue }?.0 ?? tr("Choose")) {
                    ForEach(options, id: \.0) { name, id in
                        Button(name + " · " + String(id)) { value.wrappedValue = String(id) }
                    }
                }.lineLimit(1).frame(maxWidth: 100)
            }
        }
    }
}
