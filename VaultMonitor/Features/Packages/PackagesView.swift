import SwiftUI

struct PackagesView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: PackagesViewModel
    @State private var repositories = false
    @State private var dependencies: PackageRow?
    @State private var installing = false
    @State private var action: Debian.PackageAction?

    private var busy: Bool { model.changing || model.packageJob != nil }
    private var upgradesDisabled: Bool { busy || vm.records.loading || vm.records.error != nil }

    var body: some View {
        let rows = vm.filtered
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, selection: $vm.updates,
                          titles: (tr("Installed · \(String(vm.records.value?.count ?? 0))"), tr("Updates · \(String(vm.updateCount))")),
                          label: tr("Packages"))
            } trailing: {
                if vm.records.loading { ProgressView().controlSize(.small) }
                ViewThatFits(in: .horizontal) {
                    Text(tr("From the local APT index")).font(.panelText).fixedSize()
                    Image(systemName: "info.circle").help(tr("From the local APT index"))
                }.foregroundStyle(Palette.muted)
                SearchBox(query: $vm.query, hint: tr("Search packages")).frame(minWidth: 180, maxWidth: 250).disabled(busy)
            }
            PanelToolbar {
                if let plan = model.sections.inventory?.plan(for: .python) {
                    InstallSoftwareButton(plan: plan, label: plan.title)
                        .help(tr("Repositories"))
                } else {
                    Button(tr("Repositories")) { repositories = true }.buttonStyle(ActionStyle()).fixedSize()
                }
                Button { action = .refresh } label: { Label(tr("Refresh Index"), systemImage: "arrow.clockwise") }
                    .buttonStyle(ActionStyle()).fixedSize()
            } trailing: {
                Button { vm.packageName = ""; installing = true } label: { Label(tr("Install"), systemImage: "plus") }
                    .buttonStyle(ActionStyle(primary: !vm.updates)).fixedSize()
                if vm.updates {
                    Button { action = vm.upgradeBatch } label: {
                        Label(vm.upgradeLabel, systemImage: "arrow.up.circle")
                    }.buttonStyle(ActionStyle(primary: true)).fixedSize()
                        .disabled(vm.upgradeBatch == nil)
                }
            }.disabled(busy)
            let grid = Self.grid
            RecordList(rows: rows, error: vm.records.error, loading: vm.records.loading, filtered: !vm.query.isEmpty,
                       emptyMessage: vm.updates ? tr("No updates") : tr("No packages found"),
                       selected: vm.selection, rowStyle: .singleLine, header: { grid.header }) { row in
                package(row, grid: grid)
            }
            .onChange(of: vm.selection) {
                if let id = vm.selection { inspect(id) }
            }
        }
        .sheet(isPresented: $repositories) { RepositoriesView(connection:connection) }
        .sheet(item: $dependencies) { DependenciesView(connection:connection, package:$0) }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
        .alert(tr("Install Package"), isPresented: $installing) {
            TextField(tr("For example, htop"), text: $vm.packageName)
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Next")) { action = .install(vm.packageName.trimmingCharacters(in: .whitespaces)) }
                .disabled(vm.packageName.isEmpty)
        } message: { Text(tr("Enter the exact package name from the APT repository.")) }
        .alert((action?.title ?? "") + "?", isPresented: .init(get: { action != nil }, set: { if !$0 { action = nil } }),
               presenting: action) { action in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Run")) {
                guard !busy, vm.isAvailable(action) else { return }
                do { model.startPackage(try vm.job(action)) }
                catch { model.error = error.localizedDescription }
            }
        } message: { action in
            Text(confirmation(for: action))
        }
    }

    static var grid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("Package"), weight: 40, minimum: 146),
            .init(tr("Version"), weight: 24, minimum: 102),
            .init(tr("Architecture"), weight: 10, minimum: 92),
            .init(tr("Update"), weight: 26, minimum: 120)
        ], actionsWidth: 2 * LayoutMetrics.rowActionSize + Spacing.tight)
    }

    private func inspect(_ id: String) {
        guard let row = vm.records.value?.first(where: { $0.id == id }) else { return }
        model.inspect(.record(row, title: row.name, symbol: "shippingbox", in: vm.records) { package in
            [(tr("Version"), package.version), (tr("Architecture"), package.architecture), (tr("Update"), package.update ?? "—")]
        })
    }

    private func package(_ row: PackageRow, grid: RecordGrid) -> some View {
        let open = {
            if vm.selection == row.id { inspect(row.id) } else { vm.selection = row.id }
        }
        return grid.row {
            HStack(spacing: Spacing.small) {
                if vm.updates {
                    Toggle(row.name, isOn: Binding(get: { vm.checked.contains(row.id) }, set: { selected in
                        if selected { vm.checked.insert(row.id) } else { vm.checked.remove(row.id) }
                    })).labelsHidden().toggleStyle(.checkbox).disabled(upgradesDisabled)
                }
                Text(verbatim: row.name).font(.rowTitle).help(row.name).recordLink(open: open)
            }
            Text(verbatim: row.version).truncationMode(.middle).help(row.version).recordLink(open: open)
            Text(verbatim: row.architecture).recordLink(open: open)
            if let update = row.update {
                Button { action = .upgrade(row.name) } label: {
                    Label(update, systemImage: "arrow.up.circle")
                        .foregroundStyle(Palette.accent).truncationMode(.middle)
                        .frame(minHeight: LayoutMetrics.rowActionSize)
                }.buttonStyle(.plain).help(tr("Upgrade to \(update)"))
                    .accessibilityLabel(tr("Upgrade \(row.name)") + " · " + update)
                    .disabled(upgradesDisabled)
            } else { Text("—").foregroundStyle(Palette.muted).recordLink(open: open) }
        } commands: {
            HStack(spacing: Spacing.tight) {
                IconButton("point.3.connected.trianglepath.dotted", tr("Dependencies"), subject: row.name) {
                    dependencies = vm.records.value?.first { $0.id == row.id }
                }
                IconButton("trash", tr("Remove \(row.name)")) { action = .remove(row.name) }.disabled(busy)
            }
        }
    }

    private func confirmation(for action: Debian.PackageAction) -> String {
        var lines = [tr("An APT terminal will open on \(connection.server.name). You may need to enter your sudo password.")]
        if case .upgradeSelected(let names) = action, names.count > 1 {
            lines.insert(names.prefix(8).joined(separator: ", ") + (names.count > 8 ? "…" : ""), at: 0)
        }
        switch action {
        case .upgradeAll, .upgradeSelected:
            lines.append(tr("APT will use the local index. Updates may install dependencies and restart services."))
        default: break
        }
        return lines.joined(separator: "\n\n")
    }
}
