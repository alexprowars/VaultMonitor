import SwiftUI

struct SQLAccessSheet: View {
    let connection: SSHSession
    let postgres: Bool
    let account: SQLRecord
    @State private var vm = SQLAccessViewModel()
    private var access: SQLPermissions { SQLPermissions(postgres: postgres, account: account, database: vm.database,
                                                        partialRevokes: vm.current.value?.1 == true) }

    var body: some View {
        @Bindable var vm = vm
        EditorSheet(title: tr("Privileges"), symbol: "person.badge.key.fill",
                    context: connection.server.name + " · " + account.title, dirty: !vm.choices.isEmpty) {
            HStack {
                Picker(tr("Database"), selection: $vm.database) {
                    if vm.databases.isEmpty { Text("—").tag("") }
                    ForEach(vm.databases, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                if postgres {
                    Picker(tr("Scope"), selection: $vm.scope) {
                        ForEach(SQLScope.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            Text(tr("Direct grants")).fontWeight(.semibold)
            ScrollView {
                if let error = vm.current.error { Notice(text: error) }
                else if vm.current.loading { ProgressView().controlSize(.small) }
                else {
                    let output = vm.current.value?.0.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Text(verbatim: output.isEmpty ? tr("No entries") : output)
                        .font(.codeText).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(height: 96).padding(Spacing.control).panel(Palette.field)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4), spacing: 9) {
                ForEach(vm.scope.rights(postgres), id: \.self) { right in
                    Toggle(right, isOn: Binding(get: { vm.choices.contains(right) }, set: { on in
                        if on { vm.choices.insert(right) } else { vm.choices.remove(right) }
                    })).toggleStyle(.checkbox)
                }
            }.padding(Spacing.row).panel()
            if let issue = vm.issue { Notice(text: issue) }
            Text(tr("Select privileges to grant or revoke. Inherited rights are not shown. Changes affect existing objects."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } actions: {
            Group {
                Button(tr("Revoke")) { prepare(true) }.buttonStyle(ActionStyle(destructive: true))
                Button(tr("Grant")) { prepare(false) }.buttonStyle(ActionStyle(primary: true))
            }.disabled(vm.choices.isEmpty || vm.database.isEmpty || vm.current.loading || vm.current.value == nil)
        }
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection))
        .onChange(of: vm.scope) { vm.choices.removeAll() }
        .task { await vm.loadDatabases(postgres: postgres, on: connection) }
        .task(id: vm.database) { await vm.loadPermissions(access, on: connection) }
    }

    private func prepare(_ revoke: Bool) {
        vm.prepare(access, revoke: revoke)
    }
}
