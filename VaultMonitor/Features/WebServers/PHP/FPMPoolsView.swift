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
                    let grid = RecordGrid(columns: [
                        .init(tr("Pool"), weight: 34, minimum: 110),
                        .init(tr("Address"), weight: 54, minimum: 130),
                        .init("PM", weight: 12, minimum: 68, numeric: true)
                    ], actionsWidth: LayoutMetrics.rowActionsWidth(3))
                    RecordList(rows: vm.visiblePools(in: inventory), error: nil, loading: vm.pools.loading,
                               filtered: !vm.poolQuery.isEmpty, header: { grid.header }) { pool in
                        row(pool, inventory, grid: grid)
                    }
                }
                Text(inventory.folder + "  ·  " + tr("Reload PHP-FPM to apply saved changes."))
                    .font(.detailText).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.refreshID) {
            await vm.loadPools(version, on: connection, revision: model.refreshID)
        }
    }

    private func row(_ pool: FPMPool, _ inventory: FPMInventory, grid: RecordGrid) -> some View {
        let identity = [pool["user"], pool["group"]].filter { !$0.isEmpty }.joined(separator: " · ")
        return grid.row {
            HStack(spacing: Spacing.small) {
                Glyph(name: "square.stack.3d.up")
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(pool.name).font(.rowTitle)
                    Text(pool.file).font(.detailText).foregroundStyle(Palette.muted)
                }.help(inventory.folder + pool.file)
            }
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(pool["listen"]).font(.codeDetail).help(pool["listen"]).textSelection(.enabled)
                Label(identity.isEmpty ? "—" : identity, systemImage: "person")
                    .font(.detailText).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .trailing, spacing: Spacing.tight) {
                Text(pool["pm"])
                Label(pool["pm.max_children"].isEmpty ? "—" : pool["pm.max_children"], systemImage: "cpu")
                    .font(.detailText).foregroundStyle(Palette.muted).help("pm.max_children")
            }.frame(minWidth: 68, alignment: .trailing)
        } commands: {
            HStack(spacing: Spacing.tight) {
                IconButton("slider.horizontal.3", tr("Pool settings"), subject: pool.name) {
                    editor = FPMEditorViewModel(inventory: inventory, source: pool)
                }.disabled(!pool.editable)
                    .help(pool.editable ? tr("Pool settings") + " · " + pool.name :
                            tr("Open this configuration in the file editor. The pool cannot be modified individually."))
                IconButton("doc.text", tr("Edit configuration"), subject: pool.file) {
                    vm.open("pool.d/" + pool.file, version, on: connection, workspace: model)
                }.disabled(!version.pools.contains(pool.file))
                IconButton("trash", tr("Delete pool"), subject: pool.name) {
                    model.propose { try inventory.delete(pool) }
                }.disabled(!pool.editable)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }.recordInsets(.detail).lineLimit(1).truncationMode(.middle)
            .disabled(model.changing || vm.opening || vm.pools.loading)
    }
}
