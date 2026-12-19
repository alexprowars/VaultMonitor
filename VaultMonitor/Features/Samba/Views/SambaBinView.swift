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
                    }.frame(maxWidth: 250)
                    Spacer()
                    SearchBox(query: $vm.query, hint: tr("File or user")).frame(maxWidth: 220)
                    Button(tr("Edit share")) { edit(share) }.buttonStyle(ActionStyle()).disabled(!share.editable)
                }
                if share.managedBin {
                    Label(share.days == 0 ? tr("Automatic cleanup is off.") : tr("Cron will permanently remove recycled files older than \(String(share.days)) days."),
                          systemImage: "calendar").foregroundStyle(Palette.muted)
                    RecordList(rows: vm.filtered,
                               error: vm.files.error, loading: vm.files.loading) { entry in
                        HStack(spacing: Spacing.row) {
                            Glyph(name: "doc", size: 33)
                            VStack(alignment: .leading, spacing: Spacing.tight) {
                                Text(entry.original).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Text(entry.file).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(Format.bytes(Double(entry.size))).monospacedDigit()
                            Text(Date(timeIntervalSince1970: entry.modified), format: .dateTime.day().month().year().hour().minute())
                                .foregroundStyle(Palette.muted)
                            Button(tr("Restore")) {
                                model.propose {
                                    try SambaRequest(action: "restore", revision: info.revision, name: share.name, file: entry.file, stamp: entry.stamp)
                                        .change(tr("Restore file?"), entry.file + "\n→ " + FilePath.join(share.path, entry.original)
                                                + "\n" + tr("Existing files will not be overwritten."))
                                }
                            }.buttonStyle(ActionStyle()).disabled(model.changing || vm.files.loading)
                        }.padding(Spacing.row)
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
