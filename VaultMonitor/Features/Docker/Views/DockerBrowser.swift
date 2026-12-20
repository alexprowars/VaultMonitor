import SwiftUI

struct DockerBrowser: View {
    let connection: SSHSession
    let item: ContainerRow
    @Environment(\.dismiss) private var dismiss
    @State private var directory = "/"
    @State private var file: String?
    @State private var list = Feed<[ContainerFile]>()
    @State private var text = Feed<String>()
    @State private var search = ""
    @State private var reload = UUID()

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                Label(item.name, systemImage: "shippingbox").font(.dialogTitle)
                Text(tr("Read only")).foregroundStyle(Palette.muted)
                Spacer()
                if file == nil { SearchBox(query: $search, hint: tr("Search")).frame(maxWidth: 210) }
            }.frame(minHeight: LayoutMetrics.buttonHeight)
            HStack(spacing: Spacing.small) {
                IconButton("chevron.left", tr("Back")) {
                    if file != nil { file = nil }
                    else { directory = FilePath.parent(directory); search = "" }
                }.disabled(file == nil && directory == "/")
                IconButton("house", tr("Home")) { directory = "/"; file = nil; search = "" }
                Text(verbatim: file ?? directory).monospaced().lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                IconButton("arrow.clockwise", tr("Refresh")) { reload = UUID() }
            }.padding(.horizontal, 7).panel(Palette.field)
            if let file {
                Group {
                    if let issue = text.error { PanelMessage(message: issue, failed: true) }
                    else if let value = text.value {
                        ScrollView([.vertical, .horizontal]) {
                            Text(verbatim: value).textSelection(.enabled).font(.codeText).padding(Spacing.control)
                        }
                    } else { ProgressView() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
                    .task(id: file + reload.uuidString) {
                        text = Feed<String>()
                        await text.preview(on: connection, item: item, file: file)
                    }
            } else {
                let rows = (list.value ?? []).filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                RecordList(rows: rows, error: list.error, loading: list.loading) { entry in
                    Button {
                        let path = FilePath.join(directory, entry.name)
                        if entry.folder { directory = path; search = ""; list = Feed<[ContainerFile]>() }
                        else { file = path; text = Feed<String>() }
                    } label: {
                        HStack(spacing: Spacing.control) {
                            Image(systemName: entry.folder ? "folder.fill" : entry.file ? "doc.text" : "link")
                                .frame(width: 19).foregroundStyle(entry.folder ? Palette.accent : Palette.muted)
                            Text(verbatim: entry.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if entry.file { Text(Format.bytes(Double(entry.size))).monospacedDigit() }
                            Text(entry.mode).monospaced().foregroundStyle(Palette.muted).frame(width: 55)
                            Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                        }.padding(.horizontal, Spacing.row).padding(.vertical, Spacing.compact).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!entry.folder && (!entry.file || entry.size > 524288))
                }.task(id: directory + reload.uuidString) {
                    let path = directory
                    list = Feed<[ContainerFile]>()
                    await list.loadDirectory(on: connection, item: item, path: path)
                }
            }
            HStack {
                Text(tr("Preview UTF-8 files up to 512 KB. Links are not followed.")).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
        }.frame(height: 460).sheetBody(width: 700)
    }
}
