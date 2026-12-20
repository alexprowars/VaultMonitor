import SwiftUI

struct SambaFolderPicker: View {
    let connection: SSHSession
    @State var folder: FolderTab
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Label(tr("Choose directory"), systemImage: "folder").font(.dialogTitle)
            HStack {
                IconButton("arrow.up", tr("Parent folder")) { folder.navigate(FilePath.parent(folder.path)) }
                    .disabled(folder.path == "/")
                TextField("/", text: $folder.field).formField().onSubmit { folder.navigate(folder.field) }
                IconButton("arrow.right", tr("Go")) { folder.navigate(folder.field) }
            }
            RecordList(rows: folder.rows.filter(\.directory), error: folder.error, loading: folder.loading) { entry in
                Button { folder.navigate(entry.path) } label: {
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Palette.accent)
                        Text(entry.name)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                    }.padding(Spacing.control).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.frame(height: 260)
            HStack {
                Toggle(tr("Show hidden"), isOn: $folder.hidden).toggleStyle(.checkbox)
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle())
                Button(tr("Select this folder")) { choose(folder.path); dismiss() }.buttonStyle(ActionStyle(primary: true))
                    .disabled(!folder.ready || folder.loading || folder.path != folder.field)
            }
        }.sheetBody(width: 515).task(id: folder.request) { await folder.load(connection) }
    }
}
