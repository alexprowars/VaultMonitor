import SwiftUI

struct NginxView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: NginxViewModel
    @State private var wizard = false
    @State private var details: SiteDetailsModel?

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                Text("Nginx").font(.headline)
                IconButton("doc.text", tr("Logs")) { model.openLogs(.journal("nginx.service")) }
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 250)
                Spacer(minLength: 0)
                if vm.busy || model.changing { ProgressView().controlSize(.small) }
                Button(tr("Test")) {
                    vm.validate(on: connection, workspace: model)
                }.buttonStyle(ActionStyle())
                Button(tr("Reload")) {
                    model.propose {
                        RemoteChange(title: tr("Reload Nginx?"), detail: tr("Tests the configuration and applies all pending changes."),
                                     command: NginxSite.reload, success: tr("Nginx reloaded."))
                    }
                }.buttonStyle(ActionStyle())
                Button(vm.creating ? tr("Cancel") : tr("New draft")) { vm.creating.toggle() }.buttonStyle(ActionStyle())
                Button(tr("New site")) { wizard = true }.buttonStyle(ActionStyle(primary: true))
            }.disabled(model.changing || vm.busy)
            if vm.creating {
                HStack {
                    if !vm.folders.isEmpty || !vm.folder.isEmpty {
                        Picker(tr("Site directory"), selection: $vm.folder) {
                            Text("sites-available/").tag("")
                            if !vm.folder.isEmpty && !vm.folders.contains(vm.folder) {
                                Text(vm.folder).tag(vm.folder).disabled(true)
                            }
                            ForEach(vm.folders, id: \.self) { Text($0 + "/").tag($0) }
                        }.labelsHidden().frame(maxWidth: 228).help(tr("Site directory"))
                    }
                    TextField("example.org", text: $vm.domain).formField()
                    Button(tr("Create disabled site")) {
                        vm.create(on: connection, workspace: model)
                    }.buttonStyle(ActionStyle(primary: true))
                        .disabled(vm.domain.isEmpty || (!vm.folder.isEmpty && !vm.folders.contains(vm.folder)))
                }.disabled(vm.busy || model.changing)
                if !vm.folder.isEmpty && !vm.domain.isEmpty {
                    Text(tr("Link when enabled") + " · " + vm.draft.linkPath)
                        .font(.caption.monospaced()).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).truncationMode(.middle)
                }
            }
            Text(NginxSite.folder).font(.caption.monospaced()).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            let rows = vm.filtered
            RecordList(rows: rows, error: vm.inventory.error, loading: vm.inventory.loading) { item in
                HStack(spacing: Spacing.control) {
                    Glyph(name: "globe", size: 33)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.id).fontWeight(.semibold).help(item.path)
                        if let issue = item.issue {
                            Text(issue).font(.caption).foregroundStyle(Palette.amber).help(issue)
                        } else if item.link != item.id {
                            Label("sites-enabled/" + item.link, systemImage: "link")
                                .font(.caption.monospaced()).foregroundStyle(Palette.muted)
                                .help((item.enabled ? tr("Symbolic link") : tr("Link when enabled")) + " · " + item.linkPath)
                        }
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if item.issue != nil { Text(tr("Link conflict")).foregroundStyle(Palette.amber) }
                    else {
                        StateLabel(text: item.enabled ? tr("Enabled") : tr("Disabled"), color: item.enabled ? Palette.green : Palette.muted)
                    }
                    actions(for: item)
                }.disabled(vm.busy || model.changing).padding(Spacing.control)
            }.id(vm.query)
        }
        .sheet(isPresented: $wizard) { SiteWizard(connection: connection, folders: vm.folders) }
        .sheet(item: $details) { SiteDetails(connection: connection, vm: $0) }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func actions(for item: NginxSite) -> some View {
        MoreMenu(subject: item.id) {
            Button(tr("Project"), systemImage: "globe") {
                details = SiteDetailsModel(item)
            }.disabled(item.issue != nil)
            Button(tr("Edit"), systemImage: "square.and.pencil") {
                vm.open(item, on: connection, workspace: model)
            }
            Button(item.enabled ? tr("Disable") : tr("Enable"), systemImage: "power") {
                model.propose { try item.change() }
            }.disabled(item.issue != nil)
            Divider()
            Button(tr("Delete site…"), systemImage: "trash", role: .destructive) {
                vm.requestDeletion(of: item, on: connection, workspace: model)
            }.disabled(item.issue != nil)
        }
    }
}
