import SwiftUI

struct FPMPoolsView: View {
    let connection: SSHSession
    let version: PHPInstallation
    let vm: PHPViewModel
    @Binding var editor: FPMEditorViewModel?
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.compact) {
            if let error = vm.pools.error {
                EmptyMessage(icon: "doc.badge.gearshape", title: tr("Cannot load PHP-FPM pools"), detail: error).panel()
            } else if let inventory = vm.pools.value, inventory.version == version.id {
                if inventory.pools.isEmpty {
                    EmptyMessage(icon: "square.stack.3d.up", title: tr("No pools found"),
                                 detail: tr("Create a pool or review the files in pool.d.")).panel()
                } else {
                    RecordList(rows: vm.visiblePools(in: inventory), error: nil, loading: vm.pools.loading) { pool in
                        row(pool, inventory)
                    }
                }
                Text(inventory.folder + "  ·  " + tr("Reload PHP-FPM to apply saved changes."))
                    .font(.caption).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.refreshID) {
            await vm.loadPools(version, on: connection, revision: model.refreshID)
        }
    }

    private func row(_ pool: FPMPool, _ inventory: FPMInventory) -> some View {
        let identity = [pool["user"], pool["group"]].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: Spacing.control) {
            Glyph(name: "square.stack.3d.up", size: 33)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(pool.name).font(.rowTitle)
                Text(pool.file).font(.caption).foregroundStyle(Palette.muted)
            }.frame(minWidth: 75, maxWidth: 168, alignment: .leading).help(inventory.folder + pool.file)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(pool["listen"]).font(.caption.monospaced()).help(pool["listen"]).textSelection(.enabled)
                Label(identity.isEmpty ? "—" : identity, systemImage: "person")
                    .font(.caption).foregroundStyle(Palette.muted)
            }.frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: Spacing.tight) {
                Text(pool["pm"])
                Label(pool["pm.max_children"].isEmpty ? "—" : pool["pm.max_children"], systemImage: "cpu")
                    .font(.caption).foregroundStyle(Palette.muted).help("pm.max_children")
            }.frame(minWidth: 68, alignment: .trailing)
            Button(tr("Settings")) {
                editor = FPMEditorViewModel(inventory: inventory, source: pool)
            }.buttonStyle(ActionStyle()).fixedSize().disabled(!pool.editable)
                .help(pool.editable ? tr("Pool settings") : tr("Open this configuration in the file editor. The pool cannot be modified individually."))
            IconButton("doc.text", tr("Edit configuration") + " · " + pool.file) {
                vm.open("pool.d/" + pool.file, version, on: connection, workspace: model)
            }.barControl().disabled(!version.pools.contains(pool.file))
            IconButton("trash", tr("Delete pool")) {
                model.propose { try inventory.delete(pool) }
            }.barControl().disabled(!pool.editable)
        }.padding(Spacing.control).lineLimit(1).truncationMode(.middle)
            .disabled(model.changing || vm.opening || vm.pools.loading)
    }
}
