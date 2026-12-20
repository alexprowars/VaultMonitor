import SwiftUI

struct ProcessesView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: ProcessesViewModel
    @State private var target: ProcessRow?

    var body: some View {
        VStack(spacing: Spacing.section) {
            HStack(spacing: Spacing.panel) {
                SearchBox(query: $vm.query, hint: tr("Process name, PID or user")).frame(maxWidth: 350)
                Toggle(tr("Process tree"), isOn: $vm.tree).toggleStyle(.checkbox)
                Spacer()
                Text(tr("Processes · \(String(vm.filtered.count))")).foregroundStyle(Palette.muted)
                Button { vm.paused.toggle() } label: {
                    Label(vm.paused ? tr("Continue") : tr("Pause"), systemImage: vm.paused ? "play" : "pause")
                }.buttonStyle(ActionStyle())
            }
            if let error = vm.records.error { Notice(text: error) }
            Table(vm.filtered, selection: $vm.selection, sortOrder: $vm.sort) {
                TableColumn("PID", value: \.id) { Text(String($0.id)).monospacedDigit() }.width(68)
                TableColumn(tr("Process"), value: \.name) { row in
                    HStack(spacing: Spacing.tight) {
                        if vm.tree {
                            Button {
                                if !vm.collapsed.insert(row.id).inserted { vm.collapsed.remove(row.id) }
                            } label: {
                                Image(systemName: vm.collapsed.contains(row.id) && vm.query.isEmpty ? "chevron.right" : "chevron.down")
                                    .font(.caption).frame(width: 14)
                            }.buttonStyle(.plain).opacity(row.branch ? 1 : 0).disabled(!row.branch || !vm.query.isEmpty)
                        }
                        Text(row.name).lineLimit(1)
                    }.padding(.leading, CGFloat(min(10,row.depth))*12).help(row.name + " · PPID \(row.parent)")
                }
                TableColumn(tr("User"), value: \.user).width(min: 85, ideal: 122)
                TableColumn("CPU", value: \.cpu) {
                    Text(Format.percent($0.cpu)).monospacedDigit().foregroundStyle($0.cpu >= 75 ? Palette.amber : Palette.accent)
                }.width(78)
                TableColumn(tr("Memory"), value: \.memory) { Text(Format.bytes($0.memory)).monospacedDigit() }.width(92)
                TableColumn(tr("Status"), value: \.state).width(62)
                TableColumn("") { row in
                    IconButton("xmark.circle", tr("Terminate Process")) { target = row }
                        .disabled(row.id < 2 || model.changing)
                }.width(36)
            }
            .onChange(of: vm.selection) {
                if let row = vm.records.value?.first(where: { $0.id == vm.selection }) { model.inspect(.process(row)) }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .scrollContentBackground(.hidden).panel().clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                if vm.records.value == nil && vm.records.loading { ProgressView() }
                else if vm.filtered.isEmpty && vm.records.error == nil {
                    EmptyMessage(icon: "magnifyingglass", title: tr("No results"), detail: tr("Try a different search."))
                }
            }
        }
        .task(id: "\(vm.tree)-\(vm.paused)-\(model.refreshID)") {
            await vm.load(on: connection, revision: model.refreshID)
        }
        .alert(tr("Terminate \(target?.name ?? "")?"), isPresented: .init(get: { target != nil },
                                                                     set: { if !$0 { target = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Terminate"), role: .destructive) {
                guard let target else { return }
                do { model.apply(try vm.termination(of: target), on: connection) }
                catch { model.error = error.localizedDescription }
            }
        } message: { Text(tr("On \(connection.server.name), the process with PID \(String(target?.id ?? 0)) will receive SIGTERM.")) }
    }
}
