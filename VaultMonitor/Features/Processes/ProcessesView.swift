import SwiftUI

struct ProcessesView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: ProcessesViewModel
    @State private var target: ProcessRow?

    var body: some View {
        let rows = vm.filtered
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                SearchBox(query: $vm.query, hint: tr("Process name, PID or user")).frame(minWidth: 230, maxWidth: 350)
            } trailing: {
                Toggle(tr("Process tree"), isOn: $vm.tree).toggleStyle(.checkbox).fixedSize()
                Spacer(minLength: 0)
                Text(tr("Processes · \(String(rows.count))")).foregroundStyle(Palette.muted).fixedSize()
                Button { vm.paused.toggle() } label: {
                    Label(vm.paused ? tr("Continue") : tr("Pause"), systemImage: vm.paused ? "play" : "pause")
                }.buttonStyle(ActionStyle()).fixedSize()
            }
            let grid = Self.grid
            RecordList(rows: rows, error: vm.records.error, loading: vm.records.loading,
                       filtered: !vm.query.isEmpty, selected: vm.selection, rowStyle: .singleLine, header: {
                grid.header { index, column in
                    sortButton(column, key: Self.keys[index])
                }
            }) { row in
                process(row, grid: grid)
            }
            .onChange(of: vm.selection) {
                if let id = vm.selection { inspect(id) }
            }
        }
        .task(id: "\(vm.tree)-\(vm.paused)-\(model.refreshID)") {
            await vm.load(on: connection, revision: model.refreshID)
        }
        .onChange(of: target.map(vm.canTerminate)) {
            if let target, !vm.canTerminate(target) {
                self.target = nil
                model.error = tr("Unavailable")
            }
        }
        .alert(tr("Terminate \(target?.name ?? "")?"), isPresented: .init(get: { target != nil },
                                                                     set: { if !$0 { target = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Terminate"), role: .destructive) {
                guard let target, !model.changing else { return }
                do { model.apply(try vm.termination(of: target), on: connection) }
                catch { model.error = error.localizedDescription }
            }.disabled(target.map(vm.canTerminate) != true)
        } message: { Text(tr("On \(connection.server.name), the process with PID \(String(target?.id ?? 0)) will receive SIGTERM.")) }
    }

    static var grid: RecordGrid {
        RecordGrid(columns: [
            .init("PID", weight: 4, minimum: 58, numeric: true),
            .init(tr("Process"), weight: 46, minimum: 140),
            .init(tr("User"), weight: 26, minimum: 80),
            .init("CPU", weight: 6, minimum: 64, numeric: true),
            .init(tr("Memory"), weight: 10, minimum: 85, numeric: true),
            .init(tr("Status"), weight: 8, minimum: 62)
        ], actionsWidth: LayoutMetrics.rowActionSize, spacing: Spacing.section)
    }

    private static let keys: [KeyPathComparator<ProcessRow>] = [
        .init(\.id), .init(\.name), .init(\.user), .init(\.cpu, order: .reverse),
        .init(\.memory, order: .reverse), .init(\.state)
    ]

    private func sortButton(_ column: RecordGrid.Column, key: KeyPathComparator<ProcessRow>) -> some View {
        Button { vm.sortBy(key) } label: {
            HStack(spacing: Spacing.tight) {
                Text(column.title)
                if let sort = vm.sort.first, sort.keyPath == key.keyPath {
                    Image(systemName: sort.order == .reverse ? "chevron.down" : "chevron.up")
                }
            }
            .frame(maxWidth: .infinity, minHeight: LayoutMetrics.tableHeaderHeight,
                   alignment: column.numeric ? .trailing : .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func inspect(_ id: Int) {
        guard let current = vm.records.value?.first(where: { $0.id == id }) else { return }
        model.inspect(.process(current))
    }

    private func process(_ row: ProcessRow, grid: RecordGrid) -> some View {
        let open = {
            if vm.selection == row.id { inspect(row.id) } else { vm.selection = row.id }
        }
        return grid.row {
            Text(String(row.id)).recordLink(.trailing, open: open)
            processName(row, open: open)
            Text(verbatim: row.user).help(row.user).recordLink(open: open)
            Text(Format.percent(row.cpu)).foregroundStyle(row.cpu >= 75 ? Palette.amber : Palette.Chart.cpu)
                .recordLink(.trailing, open: open)
            Text(Format.bytes(row.memory)).recordLink(.trailing, open: open)
            Text(verbatim: row.state).recordLink(open: open)
        } commands: {
            IconButton("xmark.circle", tr("Terminate Process"), subject: row.name) { target = row }
                .disabled(row.id < 2 || model.changing)
        }
    }

    private func processName(_ row: ProcessRow, open: @escaping () -> Void) -> some View {
        let collapsed = vm.collapsed.contains(row.id) && vm.query.isEmpty
        return HStack(spacing: 0) {
            if vm.tree {
                Button {
                    if !vm.collapsed.insert(row.id).inserted { vm.collapsed.remove(row.id) }
                } label: {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.smallSymbol)
                        .frame(width: LayoutMetrics.rowActionSize, height: LayoutMetrics.rowActionSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(row.branch ? 1 : 0).disabled(!row.branch || !vm.query.isEmpty)
                .accessibilityHidden(!row.branch)
                .accessibilityLabel(tr("Process tree") + " · " + row.name)
            }
            Text(verbatim: row.name).font(.rowTitle).recordLink(open: open)
        }
        .padding(.leading, CGFloat(min(10, row.depth)) * Spacing.compact)
        .help(row.name + " · PPID \(row.parent)")
    }
}
