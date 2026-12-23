import SwiftUI

struct DatabaseDumps: View {
    let target: DumpTarget
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var list = Feed<DumpList>()
    @State private var selected: DumpFile?
    @State private var confirmation = ""
    @State private var issue: String?
    @State private var pending: RemoteChange?
    @State private var refresh = UUID()
    private var expected: String { target.engine == .redis ? "db" + target.target : target.target }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Label(tr("Database dumps"), systemImage: "externaldrive").font(.dialogTitle)
                Text(target.title).lineLimit(1).foregroundStyle(Palette.muted)
                Spacer()
                IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() }.disabled(list.loading)
                IconButton("arrow.down.to.line", tr("Download to Mac")) {
                    if let selected, let folder = list.value?.path { download(selected, from: folder) }
                }.disabled(selected == nil || list.loading)
                Button(tr("Create dump")) { prepare(nil) }.buttonStyle(ActionStyle(primary: true))
                    .disabled(list.value == nil || list.loading || model.changing)
            }
            if let folder = list.value?.path {
                HStack {
                    Text(folder).lineLimit(1).truncationMode(.middle).textSelection(.enabled).monospaced()
                    Spacer()
                    Button(tr("Open in Files")) {
                        model.files.remote.add(folder)
                        model.page = .files
                        dismiss()
                    }.buttonStyle(ActionStyle())
                }
            }
            Text(tr("Server files") + " · " + target.format).fontWeight(.semibold)
            let grid = RecordGrid(columns: [
                .init(tr("Name"), weight: 85, minimum: 112),
                .init(tr("Size"), weight: 15, minimum: 84, numeric: true)
            ])
            RecordList(rows: list.value?.files ?? [], error: list.error, loading: list.loading,
                       selected: selected?.id, header: { grid.header }) { entry in
                Button {
                    selected = selected?.id == entry.id ? nil : entry
                    confirmation = ""
                } label: {
                    grid.row {
                        HStack(spacing: Spacing.small) {
                            Glyph(name: selected?.id == entry.id ? "checkmark.circle.fill" : "circle",
                                  color: selected?.id == entry.id ? Palette.accent : Palette.muted)
                            VStack(alignment: .leading, spacing: Spacing.tight) {
                                Text(verbatim: entry.name).font(.rowTitle).truncationMode(.middle).help(entry.name)
                                Text(Date(timeIntervalSince1970: Double(entry.modified)), format: .dateTime.day().month().year().hour().minute())
                                    .font(.detailText).foregroundStyle(Palette.muted)
                            }
                        }
                        Text(Format.bytes(Double(entry.size)))
                    }.recordInsets(.detail).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if let issue { Notice(text: issue) }
            if selected != nil {
                Text(target.engine == .redis ? tr("Restores keys only into an empty database. A failure can leave some keys restored.") :
                        tr("Existing data may be replaced. A recovery dump is created first. Only restore trusted files."))
                    .foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom) {
                DraftCancel(dirty: !confirmation.isEmpty, title: tr("Close"))
                Spacer()
                if selected != nil {
                    Field(label: tr("Type to confirm") + " · " + expected) {
                        TextField(expected, text: $confirmation).formField()
                    }.frame(maxWidth: 250).lineLimit(1).truncationMode(.middle).help(expected)
                }
                Button(tr("Restore")) { if let selected { prepare(selected) } }
                    .buttonStyle(ActionStyle(destructive: true)).disabled(selected == nil || confirmation != expected || model.changing || list.loading)
            }
        }.frame(height: 435).sheetBody(width: 675)
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
        .task(id: refresh) {
            selected = nil
            issue = nil
            list = Feed<DumpList>()
            await list.loadDumps(on: connection, target: target)
        }
    }

    private func download(_ entry: DumpFile, from folder: String) {
        let picker = NSSavePanel()
        picker.nameFieldStringValue = entry.name
        picker.canCreateDirectories = true
        picker.begin { response in
            guard response == .OK, let url = picker.url, model.session === connection, !model.access.locked else { return }
            do {
                try FilePath.validate(entry.name)
                guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure(tr("Choose a new file name.")) }
                let transfer = TransferRequest(source: FilePath.join(folder, entry.name), destination: url.path,
                                               fromServer: true, toServer: false, expectedFileSize: entry.size)
                model.files.transfers.enqueue(transfer, session: connection)
                model.files.local.add(url.deletingLastPathComponent().path)
                model.page = .files
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }

    private func prepare(_ file: DumpFile?) {
        do { pending = try target.change(file) }
        catch { issue = error.localizedDescription }
    }
}
