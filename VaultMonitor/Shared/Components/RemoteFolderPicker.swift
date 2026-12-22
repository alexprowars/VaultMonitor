import SwiftUI

struct RemoteFolderPicker: View {
    let connection: SSHSession
    @State var folder: FolderTab
    var root = "/"
    var canChoose: (String) -> Bool = { _ in true }
    var canCreateIn: (String) -> Bool = { _ in true }
    var createFolder: ((String) async throws -> Void)?
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var name = ""
    @State private var creating = false
    @State private var creationError: String?
    @FocusState private var nameFocused: Bool

    private func insideRoot(_ path: String) -> Bool {
        root == "/" || ((path == root || path.hasPrefix(root + "/")) && !path.split(separator: "/").contains(".."))
    }

    private func go() {
        if insideRoot(folder.field) { folder.navigate(folder.field) }
    }

    private var ready: Bool {
        folder.ready && !folder.loading && folder.path == folder.field && insideRoot(folder.path)
    }

    private var newPath: String? {
        let leaf = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ready, canCreateIn(folder.path), (try? FilePath.validate(leaf)) != nil else { return nil }
        let path = FilePath.join(folder.path, leaf)
        return insideRoot(path) && canChoose(path) ? path : nil
    }

    private func create() {
        guard !creating, let path = newPath, let createFolder else { return }
        naming = false
        creating = true
        creationError = nil
        Task {
            defer { creating = false }
            do {
                try await createFolder(path)
                folder.navigate(path)
            } catch { creationError = error.localizedDescription }
        }
    }

    private var namePrompt: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Text(tr("New folder")).font(.headline)
            Text(folder.path).font(.codeText).foregroundStyle(Palette.muted)
                .lineLimit(1).truncationMode(.middle)
            TextField(tr("Name"), text: $name).formField().focused($nameFocused)
                .onSubmit { create() }
            HStack {
                Spacer()
                Button(tr("Cancel")) { naming = false }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Create")) { create() }.buttonStyle(ActionStyle(primary: true))
                    .keyboardShortcut(.defaultAction).disabled(newPath == nil)
            }
        }.padding(Spacing.section).frame(width: 336).onAppear { nameFocused = true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Label(tr("Choose directory"), systemImage: "folder").font(.dialogTitle)
                Spacer()
                if creating { ProgressView().controlSize(.small) }
                if createFolder != nil {
                    Button { name = ""; naming = true } label: {
                        Label(tr("New folder"), systemImage: "folder.badge.plus")
                    }.buttonStyle(ActionStyle()).disabled(!ready || !canCreateIn(folder.path))
                        .popover(isPresented: $naming) { namePrompt }
                }
            }
            HStack {
                IconButton("arrow.up", tr("Parent folder")) { folder.navigate(FilePath.parent(folder.path)) }
                    .disabled(folder.path == root || folder.path == "/")
                TextField("/", text: $folder.field).formField().onSubmit { go() }
                IconButton("arrow.right", tr("Go")) { go() }.disabled(!insideRoot(folder.field))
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
            if let creationError { Notice(text: creationError) }
            HStack {
                Toggle(tr("Show hidden"), isOn: $folder.hidden).toggleStyle(.checkbox)
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle())
                Button(tr("Select this folder")) { choose(folder.path); dismiss() }.buttonStyle(ActionStyle(primary: true))
                    .disabled(!ready || !canChoose(folder.path))
            }
        }.sheetBody(width: 515).disabled(creating).interactiveDismissDisabled(creating)
        .task(id: folder.request) {
            creationError = nil
            await folder.load(connection)
        }
    }
}
