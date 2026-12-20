import SwiftUI

struct PackagesView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: PackagesViewModel
    @State private var repositories = false
    @State private var dependencies: PackageRow?
    @State private var installing = false
    @State private var action: Debian.PackageAction?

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
            }
            HStack {
                Picker(tr("Packages"), selection: $vm.updates) {
                    Text(tr("Installed · \(String(vm.records.value?.count ?? 0))")).tag(false)
                    Text(tr("Updates · \(String(vm.records.value?.filter { $0.update != nil }.count ?? 0))")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 350)
                Spacer()
                if vm.records.loading { ProgressView().controlSize(.small) }
                Text(tr("From the local APT index")).foregroundStyle(Palette.muted).font(.callout)
            }
            if let error = vm.records.error { Notice(text: error) }
            Table(vm.filtered, selection: $vm.selection) {
                TableColumn(tr("Package"), value: \.name).width(min: 124, ideal: 200)
                TableColumn(tr("Version"), value: \.version)
                TableColumn(tr("Architecture"), value: \.architecture).width(94)
                TableColumn(tr("Update")) { row in
                    if let update = row.update {
                        Button { action = .upgrade(row.name) } label: {
                            Label(update, systemImage: "arrow.up.circle").foregroundStyle(Palette.accent).lineLimit(1)
                        }.buttonStyle(.plain).help(tr("Upgrade to \(update)"))
                    } else { Text("—").foregroundStyle(Palette.muted) }
                }
                TableColumn("") { row in
                    HStack(spacing: 0) {
                        IconButton("point.3.connected.trianglepath.dotted", tr("Dependencies")) { dependencies = row }
                        IconButton("trash", tr("Remove \(row.name)")) { action = .remove(row.name) }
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
        .alert((action?.title ?? "") + "?", isPresented: .init(get: { action != nil }, set: { if !$0 { action = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Run")) {
                guard let action else { return }
                do { model.packageJob = try vm.job(action) }
                catch { model.error = error.localizedDescription }
            }
        } message: {
            Text(tr("An APT terminal will open on \(connection.server.name). You may need to enter your sudo password."))
        }
    }
}
