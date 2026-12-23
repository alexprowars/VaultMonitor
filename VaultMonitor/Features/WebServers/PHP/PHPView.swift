import SwiftUI

struct PHPView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: PHPViewModel
    @State private var install = false
    @State private var editor: FPMEditorViewModel?

    var body: some View {
        let list = vm.versions.value ?? []
        let version = list.first { $0.id == vm.selected } ?? list.first
        VStack(spacing: Spacing.control) {
            HStack {
                if let version {
                    Picker(tr("Version"), selection: Binding(get: { version.id }, set: { vm.selected = $0; vm.query = ""; vm.poolQuery = "" })) {
                        ForEach(list) { item in
                            Text("PHP \(item.id)" + (item.preferred ? " · CLI" : "")).tag(item.id)
                        }
                    }.fittedPicker(maxWidth: 190)
                    if version.hasCLI {
                        Button("CLI · php.ini") { vm.open("cli/php.ini", version, on: connection, workspace: model) }
                            .buttonStyle(ActionStyle()).disabled(vm.opening || model.changing)
                    }
                    if version.hasCLI && !version.preferred {
                        IconButton("checkmark.circle", tr("Set as default CLI")) { model.propose { try version.change(.useCLI) } }
                    }
                }
                Spacer()
                Button(tr("Install PHP or extension")) {
                    vm.package = version.map { "php" + $0.id + "-" } ?? "php-fpm"
                    install = true
                }.buttonStyle(ActionStyle(primary: true))
            }
            if let error = vm.versions.error { Notice(text: error); Spacer() }
            else if let version, version.fpm {
                service(version)
                PanelToolbar {
                    PanelTabs(section: $vm.section, titles: [tr("Pools"), tr("FPM extensions"), "OPcache"])
                } trailing: {
                    if vm.section == 0 {
                        SearchBox(query: $vm.poolQuery, hint: tr("Pool or socket")).frame(minWidth: 170, maxWidth: 235)
                        CreateButton(tr("New pool")) {
                            if let data = vm.pools.value { editor = FPMEditorViewModel(inventory: data) }
                        }.disabled(vm.pools.value?.version != version.id || vm.pools.error != nil || vm.pools.loading || model.changing)
                    } else if vm.section == 1 {
                        SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 170, maxWidth: 250)
                    }
                }
                if vm.section == 0 {
                    RequiresSoftware(.python) {
                        FPMPoolsView(connection: connection, version: version, vm: vm, editor: $editor).id(version.id)
                    }
                } else if vm.section == 1 { extensions(version) }
                else {
                    RequiresSoftware(.fastCGI, .python) {
                        OPcacheView(connection: connection, version: version, vm: vm.opcache)
                    }
                }
            }
            else if vm.versions.loading { ProgressView(); Spacer() }
            else {
                RequiresSoftware(.php) {
                    EmptyMessage(icon: "shippingbox", title: tr("PHP-FPM is not installed"), detail: tr("Install a versioned package such as php8.4-fpm."))
                }
            }
        }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
        .sheet(item: $editor) { draft in
            FPMEditor(connection: connection, vm: draft)
        }
        .alert(tr("Install PHP or extension"), isPresented: $install) {
            TextField(tr("Package"), text: $vm.package)
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Install")) {
                do { model.packageJob = try vm.packageJob() }
                catch { model.error = error.localizedDescription }
            }
        } message: { Text(tr("Enter a PHP package such as php8.4-fpm or php8.4-curl.") + "\n" + tr("An APT terminal will open on \(connection.server.name). You may need to enter your sudo password.")) }
    }

    private func service(_ version: PHPInstallation) -> some View {
        VStack(spacing: 11) {
            HStack {
                Glyph(name: "gearshape.2", size: 32)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(version.unit).fontWeight(.semibold)
                    StateLabel(.running(version.running))
                }
                Spacer()
                IconButton("doc.text", tr("Logs")) { model.openLogs(.journal(version.unit)) }
                action(version, .test)
                if version.running { action(version, .restart) }
                action(version, version.running ? .stop : .start)
            }
            HStack {
                Menu {
                    Button("FPM · php.ini") { vm.open("php.ini", version, on: connection, workspace: model) }
                    Button("php-fpm.conf") { vm.open("php-fpm.conf", version, on: connection, workspace: model) }
                    if !version.pools.isEmpty { Divider() }
                    ForEach(version.pools, id: \.self) { pool in
                        Button("pool.d/" + pool) { vm.open("pool.d/" + pool, version, on: connection, workspace: model) }
                    }
                } label: { Label(tr("Edit configuration"), systemImage: "square.and.pencil") }
                .fixedSize()
                if vm.opening { ProgressView().controlSize(.small) }
                if version.running { action(version, .reload) }
                Spacer()
                Toggle(tr("Enabled at boot"), isOn: Binding(get: { version.automatic }, set: { enabled in
                    model.propose { try version.change(enabled ? .enable : .disable) }
                })).toggleStyle(.checkbox)
            }
        }.disabled(model.changing || vm.opening).padding(Spacing.row).panel()
    }

    private func action(_ version: PHPInstallation, _ action: PHPInstallation.Action) -> some View {
        Button(action.title) { model.propose { try version.change(action) } }.buttonStyle(ActionStyle())
    }

    private func extensions(_ version: PHPInstallation) -> some View {
        let grid = RecordGrid.nameAndStatus(tr("Name"), actionsWidth: LayoutMetrics.rowActionSize)
        return RecordList(rows: vm.modules(in: version), error: nil, loading: false,
                   filtered: !vm.query.isEmpty, header: { grid.header }) { mod in
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "puzzlepiece.extension")
                    Text(mod.id).font(.rowTitle).help(mod.id)
                }
                StateLabel(.enabled(mod.enabled))
            } commands: {
                IconButton(mod.enabled ? "power.circle.fill" : "power.circle",
                           mod.enabled ? tr("Disable") : tr("Enable"), subject: mod.id) {
                    model.propose { try version.toggle(mod) }
                }.disabled(model.changing)
            }.recordInsets()
        }
    }
}
