import SwiftUI

struct NginxView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: NginxViewModel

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
                Button(vm.creating ? tr("Cancel") : tr("New site")) { vm.creating.toggle() }.buttonStyle(ActionStyle(primary: !vm.creating))
            }.disabled(model.changing || vm.busy)
            if vm.creating {
                HStack {
                    TextField("example.org", text: $vm.domain).formField()
                    Button(tr("Create disabled site")) {
                        vm.create(on: connection, workspace: model)
                    }.buttonStyle(ActionStyle(primary: true)).disabled(vm.domain.isEmpty || vm.busy)
                }
            }
            Text(NginxSite.folder).font(.caption.monospaced()).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            let rows = vm.filtered
            RecordList(rows: rows, error: vm.sites.error, loading: vm.sites.loading) { item in
                HStack(spacing: Spacing.control) {
                    Glyph(name: "globe", size: 33)
                    Text(item.id).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if item.conflict { Text(tr("Link conflict")).foregroundStyle(Palette.amber) }
                    else {
                        StateLabel(text: item.enabled ? tr("Enabled") : tr("Disabled"), color: item.enabled ? Palette.green : Palette.muted)
                    }
                    Button(tr("Edit")) {
                        vm.open(item, on: connection, workspace: model)
                    }.buttonStyle(ActionStyle())
                    Button(item.enabled ? tr("Disable") : tr("Enable")) {
                        model.propose { try item.change() }
                    }.buttonStyle(ActionStyle()).disabled(item.conflict)
                }.disabled(vm.busy || model.changing).padding(Spacing.control)
            }
        }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }
}
