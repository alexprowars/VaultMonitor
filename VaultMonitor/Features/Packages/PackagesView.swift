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
        VStack(spacing: 15) {
            HStack(spacing: Spacing.control) {
                SearchBox(query: $vm.query, hint: tr("Search packages"))
                Spacer(minLength: 0)
                if let plan = model.sections.inventory?.plan(for: .python) {
                    InstallSoftwareButton(plan: plan, label: plan.title)
                        .help(tr("Repositories"))
                } else {
                    Button(tr("Repositories")) { repositories = true }.buttonStyle(ActionStyle())
                }
                Button { action = .refresh } label: { Label(tr("Refresh Index"), systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(ActionStyle())
                Button { vm.packageName = ""; installing = true } label: { Label(tr("Install"), systemImage: "plus") }
                    .buttonStyle(ActionStyle(primary: true))
            }.disabled(busy)
            HStack {
                Picker(tr("Packages"), selection: $vm.updates) {
                    Text(tr("Installed · \(String(vm.records.value?.count ?? 0))")).tag(false)
                    Text(tr("Updates · \(String(vm.updateCount))")).tag(true)
                }.panelTabStyle().frame(width: 350)
                Spacer(minLength: 0)
                if vm.records.loading { ProgressView().controlSize(.small) }
                ViewThatFits(in: .horizontal) {
                    Text(tr("From the local APT index")).font(.callout).fixedSize()
                    Image(systemName: "info.circle").help(tr("From the local APT index"))
                }.foregroundStyle(Palette.muted)
                if vm.updates {
                    Button { action = vm.upgradeBatch } label: {
                        Label(vm.upgradeLabel, systemImage: "arrow.up.circle")
                    }.buttonStyle(ActionStyle(primary: true)).fixedSize()
                        .disabled(busy || vm.upgradeBatch == nil)
                }
            }
            if let error = vm.records.error { Notice(text: error) }
            Table(vm.filtered, selection: $vm.selection) {
                TableColumn(tr("Package")) { row in
                    HStack(spacing: Spacing.compact) {
                        if vm.updates {
                            Toggle(row.name, isOn: Binding(get: { vm.checked.contains(row.id) }, set: { selected in
                                if selected { vm.checked.insert(row.id) } else { vm.checked.remove(row.id) }
                            })).labelsHidden().toggleStyle(.checkbox).disabled(upgradesDisabled)
                        }
                        Text(verbatim: row.name).lineLimit(1).help(row.name)
                    }
                }.width(min: 124, ideal: 160)
                TableColumn(tr("Version")) { row in
                    Text(verbatim: row.version).lineLimit(1).truncationMode(.middle).help(row.version)
                }.width(min: 72, ideal: 124)
                TableColumn(tr("Architecture"), value: \.architecture).width(94)
                TableColumn(tr("Update")) { row in
                    if let update = row.update {
                        Button { action = .upgrade(row.name) } label: {
                            Label(update, systemImage: "arrow.up.circle")
                                .foregroundStyle(Palette.accent).lineLimit(1).truncationMode(.middle)
                        }.buttonStyle(.plain).help(tr("Upgrade to \(update)"))
                            .accessibilityLabel(tr("Upgrade \(row.name)") + " · " + update)
                            .disabled(upgradesDisabled)
                    } else { Text("—").foregroundStyle(Palette.muted) }
                }.width(min: 78, ideal: 139)
                TableColumn("") { row in
                    HStack(spacing: 0) {
                        IconButton("point.3.connected.trianglepath.dotted", tr("Dependencies")) { dependencies = row }
                        IconButton("trash", tr("Remove \(row.name)")) { action = .remove(row.name) }
                            .disabled(busy)
                    }
                }.width(69)
            }
            .onChange(of: vm.selection) {
                if let row = vm.records.value?.first(where: { $0.id == vm.selection }) {
                    model.inspect(.details(row.name, "shippingbox", { [(tr("Version"), row.version), (tr("Architecture"), row.architecture),
                        (tr("Update"), row.update ?? "—")] }))
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .scrollContentBackground(.hidden).panel().clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                if vm.filtered.isEmpty && vm.records.value != nil {
                    EmptyMessage(icon: "shippingbox", title: vm.updates && vm.query.isEmpty ? tr("No updates") : tr("No packages found"),
                                 detail: vm.updates ? tr("Refresh the APT index or check the filter.") : tr("Try a different search."))
                }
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
                guard !busy else { return }
                do { model.packageJob = try vm.job(action) }
                catch { model.error = error.localizedDescription }
            }
        } message: { action in
            Text(confirmation(for: action))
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
