import SwiftUI

struct NginxView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: NginxViewModel
    @State private var wizard = false

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                Text("Nginx").font(.groupHeading)
                IconButton("doc.text", tr("Logs"), subject: "Nginx") { model.openLogs(.journal("nginx.service")) }
                SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 148, maxWidth: 250)
            } trailing: {
                if vm.busy || model.changing { ProgressView().controlSize(.small) }
                Button(tr("Test")) {
                    vm.validate(on: connection, workspace: model)
                }.buttonStyle(ActionStyle()).fixedSize()
                Button(tr("Reload")) {
                    model.propose {
                        RemoteChange(title: tr("Reload Nginx?"), detail: tr("Tests the configuration and applies all pending changes."),
                                     command: NginxSite.reload, success: tr("Nginx reloaded."))
                    }
                }.buttonStyle(ActionStyle()).fixedSize()
                if vm.creating {
                    DraftCancel(dirty: vm.hasDraft, onCancel: vm.clearDraft)
                } else {
                    CreateButton(tr("New draft"), primary: false) { vm.creating = true }
                }
                CreateButton(tr("New site")) { wizard = true }
            }.disabled(model.changing || vm.busy)
            if vm.creating {
                HStack(alignment: .bottom) {
                    if !vm.folders.isEmpty || !vm.folder.isEmpty {
                        Field(label: tr("Site directory")) {
                            SiteDirectoryPicker(folders: vm.folders, selection: $vm.folder)
                        }.frame(maxWidth: 228)
                    }
                    Field(label: tr("Domain")) { TextField("example.org", text: $vm.domain).formField() }
                    Button(tr("Create disabled site")) {
                        vm.create(on: connection, workspace: model)
                    }.buttonStyle(ActionStyle(primary: true)).fieldControl()
                        .disabled(vm.domain.isEmpty || (!vm.folder.isEmpty && !vm.folders.contains(vm.folder)))
                }.disabled(vm.busy || model.changing)
                if !vm.folder.isEmpty && !vm.domain.isEmpty {
                    Text(tr("Link when enabled") + " · " + vm.draft.linkPath)
                        .font(.codeDetail).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).truncationMode(.middle)
                }
            }
            Text(NginxSite.folder).font(.codeDetail).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            let rows = vm.filtered
            let grid = RecordGrid.nameAndStatus(tr("Name"), actionsWidth: LayoutMetrics.rowActionSize)
            RecordList(rows: rows, error: vm.inventory.error, loading: vm.inventory.loading,
                       filtered: !vm.query.isEmpty, header: { grid.header }) { item in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "globe", size: 33)
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(item.id).font(.rowTitle).help(item.path)
                            if let issue = item.issue {
                                Text(issue).font(.detailText).foregroundStyle(Palette.amber).help(issue)
                            } else if item.link != item.id {
                                Label("sites-enabled/" + item.link, systemImage: "link")
                                    .font(.codeDetail).foregroundStyle(Palette.muted)
                                    .help((item.enabled ? tr("Symbolic link") : tr("Link when enabled")) + " · " + item.linkPath)
                            }
                        }.lineLimit(1).truncationMode(.middle)
                    }
                    if item.issue != nil { Text(tr("Link conflict")).foregroundStyle(Palette.amber) }
                    else {
                        StateLabel(.enabled(item.enabled))
                    }
                } commands: {
                    actions(for: item)
                }.disabled(vm.busy || model.changing).recordInsets(item.issue != nil || item.link != item.id ? .detail : .singleLine)
            }.id(vm.query)
        }
        .sheet(isPresented: $wizard) { SiteWizard(connection: connection, folders: vm.folders) }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func actions(for item: NginxSite) -> some View {
        MoreMenu(subject: item.id) {
            Button(tr("Project"), systemImage: "globe") {
                model.sections.web.open(item)
            }.disabled(item.issue != nil)
            Button(tr("Edit"), systemImage: "square.and.pencil") {
                vm.open(item, on: connection, workspace: model)
            }
            Button(item.enabled ? tr("Disable") : tr("Enable"), systemImage: "power") {
                model.propose {
                    try item.change().requiring(vm.inventory) { inventory in
                        inventory.sites.contains { $0.id == item.id && $0.issue == nil &&
                            $0.enabled == item.enabled && $0.link == item.link }
                    }
                }
            }.disabled(item.issue != nil)
            Divider()
            Button(tr("Delete site…"), systemImage: "trash", role: .destructive) {
                model.sections.web.deletingSite = item
            }.disabled(item.issue != nil)
        }
    }
}
