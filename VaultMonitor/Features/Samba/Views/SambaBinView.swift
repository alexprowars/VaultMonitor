import SwiftUI

struct SambaBinView: View {
    let connection: SSHSession
    let info: SambaInventory
    @Environment(Workspace.self) private var model
    @Bindable var vm: SambaBinViewModel
    let edit: (SambaShare) -> Void
    private var folders: [SambaShare] { info.shares.filter(\.directory) }
    private var current: SambaShare? {
        folders.first { $0.name == vm.selected } ?? folders.first { $0.managedBin } ?? folders.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            if let share = current {
                HStack {
                    Picker(tr("Share"), selection: Binding(get: { share.name }, set: { vm.selected = $0; vm.query = "" })) {
                        ForEach(folders) { item in Text(item.name).tag(item.name) }
                    }.fittedPicker(maxWidth: 250)
                    Spacer()
                    Button(tr("Edit share")) { edit(share) }.buttonStyle(ActionStyle()).disabled(!share.editable)
                }
                if share.managedBin {
                    Label(share.days == 0 ? tr("Automatic cleanup is off.") : tr("Cron will permanently remove recycled files older than \(String(share.days)) days."),
                          systemImage: "calendar").foregroundStyle(Palette.muted)
                    let grid = RecordGrid.fileHistory(actionsWidth: LayoutMetrics.rowActionSize)
                    RecordList(rows: vm.filtered, error: vm.files.error, loading: vm.files.loading,
                               filtered: !vm.query.isEmpty, header: { grid.header }) { entry in
                        grid.row {
                            HStack(spacing: Spacing.small) {
                                Glyph(name: "doc")
                                VStack(alignment: .leading, spacing: Spacing.tight) {
                                    Text(entry.original).font(.rowTitle).help(entry.original)
                                    Text(entry.file).font(.detailText).foregroundStyle(Palette.muted).help(entry.file)
                                }.truncationMode(.middle)
                            }
                            Text(Format.bytes(Double(entry.size)))
                            Text(Date(timeIntervalSince1970: entry.modified), format: .dateTime.day().month().year().hour().minute())
                                .foregroundStyle(Palette.muted)
                        } commands: {
                            IconButton("arrow.uturn.backward", tr("Restore"), subject: entry.original) {
                                model.propose {
                                    try SambaRequest(action: "restore", revision: info.revision, name: share.name, file: entry.file, stamp: entry.stamp)
                                        .change(tr("Restore file?"), entry.file + "\n→ " + FilePath.join(share.path, entry.original)
                                                + "\n" + tr("Existing files will not be overwritten."))
                                        .requiring(vm.files) { files in
                                            files.contains { $0.id == entry.id && $0.stamp == entry.stamp }
                                        }
                                        .requiring(model.sections.samba.inventory) { [revision = info.revision] inventory in
                                            inventory.contains(share, revision: revision)
                                        }
                                }
                            }.disabled(model.changing || vm.files.loading)
                        }.recordInsets(.detail)
                    }.task(id: share.name + info.revision + model.refreshID.uuidString) {
                        await vm.load(share, info: info, on: connection, revision: model.refreshID)
                    }
                } else {
                    EmptyMessage(icon: "trash", title: tr("Recycle bin"),
                                 detail: share.recycle ? tr("This share has a custom recycle repository. Its contents and retention policy are managed on the server.")
                                                      : tr("Enable the recycle bin under Edit share → macOS and recycle bin.")).panel()
                }
            } else { PanelMessage(message: tr("No shared folders")).panel() }
        }
    }
}
