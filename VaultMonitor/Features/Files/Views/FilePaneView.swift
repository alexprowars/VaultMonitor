import SwiftUI
import QuickLook

struct FilePaneView: View {
    @Environment(Workspace.self) private var model
    let pane: FilePane
    let remote: Bool
    let connection: SSHSession
    @AppStorage(EditorApplication.key) private var editorPath = ""
    @State private var properties: FileEntry?
    @State private var action: FileOperation = .file
    @State private var editing = false
    @State private var removing = false
    @State private var created: OpenDocument?
    @State private var input = ""
    @State private var targets: [FileEntry] = []
    private var browser: FileBrowser { model.files }
    private var tab: FolderTab { pane.current }
    private var session: SSHSession? { remote ? connection : nil }
    private var cannotWrite: Bool { remote && connection.profile.readOnly }
    private var destination: FolderTab { (remote ? browser.local : browser.remote).current }

    var body: some View {
        @Bindable var tab = pane.current
        let rows = tab.rows
        let selected = rows.filter { tab.selection.contains($0.id) }
        VStack(spacing: 7) {
            HStack {
                Label(remote ? connection.server.name : tr("This Mac"), systemImage: remote ? "server.rack" : "desktopcomputer")
                    .fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 0)
                if tab.loading { ProgressView().controlSize(.mini) }
                Button {
                    browser.copy(selected, upload: !remote, session: connection)
                } label: {
                    Label(remote ? tr("Download files") : tr("Upload files"), systemImage: remote ? "arrow.left" : "arrow.right")
                }.buttonStyle(ActionStyle(primary: true))
                    .disabled((!remote && connection.profile.readOnly) || selected.isEmpty || !destination.ready || !tab.ready || selected.contains(where: \.link) || browser.busy)
            }
            tabs
            FileLocationBar(tab: tab, remote: remote)
            HStack(spacing: 3) {
                SearchBox(query: $tab.query, hint: tr("Search"))
                IconButton("folder.badge.plus", tr("New folder")) { prompt(.folder) }.disabled(cannotWrite || !tab.ready || browser.busy)
                IconButton("doc.badge.plus", tr("New file")) { prompt(.file) }.disabled(cannotWrite || !tab.ready || browser.busy)
                MoreMenu(subject: remote ? connection.server.name : tr("This Mac")) {
                    Toggle(tr("Hidden files"), isOn: $tab.hidden)
                    Picker(tr("Sort by"), selection: $tab.order) {
                        Text(tr("Name")).tag(0)
                        Text(tr("Size")).tag(1)
                        Text(tr("Modified")).tag(2)
                    }
                    Divider()
                    commands(selected)
                }
            }
            if let error = tab.error {
                PanelMessage(message: error, failed: true).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FileTable(rows: rows, selection: $tab.selection, remote: remote, folder: tab.ready ? tab.path : nil,
                          connection: connection, queue: browser.transfers, preview: preview, open: open) { items in
                    NSHostingMenu(rootView: commands(items))
                }
                .overlay {
                    if rows.isEmpty && !tab.loading {
                        PanelMessage(message: tab.query.isEmpty ? tr("No entries") : tr("No matches")).allowsHitTesting(false)
                    }
                }
            }
            HStack(spacing: 3) {
                Text("\(selected.count) / \(rows.count)").monospacedDigit()
                if selected.count == 1, let date = selected.first?.modified {
                    Text(date, format: .dateTime.day().month().hour().minute()).lineLimit(1)
                }
                Spacer(minLength: 0)
                IconButton("square.and.pencil", tr("Open")) { if let item = selected.first { open(item) } }
                    .disabled(selected.count != 1 || browser.busy)
                IconButton("pencil", tr("Rename")) { prompt(.rename, selected) }.disabled(cannotWrite || selected.count != 1 || browser.busy)
                IconButton("trash", tr("Delete")) { prompt(.remove, selected) }.disabled(cannotWrite || selected.isEmpty || browser.busy)
            }.font(.detailText).foregroundStyle(Palette.muted)
        }
        .padding(Spacing.control).frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        .task(id: tab.request) { await tab.load(session) }
        .sheet(item: $properties) { item in FileAccessEditor(item: item, connection: session) }
        .sheet(isPresented: $editing, onDismiss: openCreatedFile) {
            FileNameEditor(operation: action, items: targets, folder: tab.path, session: session,
                           original: input, name: input) { created = $0 }
        }
        .alert(tr("Delete"), isPresented: $removing) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Delete"), role: .destructive) {
                browser.perform(.remove, items: targets, name: "", folder: tab.path, session: session, access: model.access)
            }
        } message: {
            Text((remote ? tr("Delete permanently? Only empty folders can be deleted.") : tr("Move to Trash?")) + "\n" +
                (targets.isEmpty ? tab.path : targets.prefix(5).map(\.path).joined(separator: "\n")) +
                (targets.count > 5 ? "\n…" : ""))
        }
    }

    private var tabs: some View {
        HStack(spacing: Spacing.tight) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(pane.tabs) { item in
                            HStack(spacing: 5) {
                                Button((item.path as NSString).lastPathComponent) { pane.current = item }
                                    .lineLimit(1).frame(maxWidth: 140).help(item.path)
                                if pane.tabs.count > 1 {
                                    Button { pane.close(item) } label: { Image(systemName: "xmark").font(.detailLabel) }
                                }
                            }.buttonStyle(.plain).padding(.horizontal, 9).frame(height: 26)
                            .foregroundStyle(item === tab ? Palette.text : Palette.muted)
                            .background(item === tab ? Palette.selection : .clear, in: .rect(cornerRadius: 7))
                            .id(item.id)
                        }
                    }
                }.onChange(of: tab.id) { reader.scrollTo(tab.id) }
            }
            IconButton("plus", tr("New tab")) { pane.add(tab.path) }
        }.frame(height: 28)
    }

    @ViewBuilder private func commands(_ items: [FileEntry]) -> some View {
        if items.count == 1, let item = items.first {
            Button(tr("Open")) { open(item) }.disabled(browser.busy)
            if item.file {
                Button(tr("Quick Look") + "   ␣") { preview(item) }.disabled(browser.busy)
                let app = EditorApplication.url(editorPath)
                Button(tr("Edit in") + " " + app.deletingPathExtension().lastPathComponent) {
                    external(item, application: app)
                }.disabled(cannotWrite || browser.busy)
                Button(tr("Choose editor…")) {
                    Task {
                        if let url = await EditorApplication.choose(), model.session === connection, !model.access.locked {
                            editorPath = url.path
                            external(item, application: url)
                        }
                    }
                }.disabled(cannotWrite || browser.busy)
            }
            if item.directory {
                Button(tr("Open in new tab")) { pane.add(item.path) }
                if remote {
                    Button(tr("Share via Samba…")) {
                        model.files.sambaPath = item.path
                        model.page = .samba
                    }
                }
            }
            Button(tr("Rename")) { prompt(.rename, items) }.disabled(cannotWrite || browser.busy)
            Button(tr("Owner and permissions")) { properties = item }.disabled(cannotWrite || item.link || browser.busy)
            Button(tr("Create symbolic link")) { prompt(.symlink, items) }.disabled(cannotWrite || browser.busy)
            Button(tr("Details")) {
                model.inspect(.details(item.name, item.icon, {
                    [(tr("Path"), item.path), (tr("Size"), Format.bytes(Double(item.size))),
                     (tr("Permissions"), item.permissions), ("UID", item.uid.map(String.init) ?? "—"),
                     ("GID", item.gid.map(String.init) ?? "—"),
                     (tr("Modified"), item.modified?.formatted(.dateTime.day().month().year().hour().minute().locale(Localization.shared.selection.locale)) ?? "—")]
                }))
            }
        }
        if !items.isEmpty {
            Button(remote ? tr("Download files") : tr("Upload files")) { browser.copy(items, upload: !remote, session: connection) }
                .disabled((!remote && connection.profile.readOnly) || browser.busy || !destination.ready)
            Menu(tr("Archives")) {
                Button(tr("Create ZIP")) { prompt(.zip, items) }
                Button(tr("Create TAR.GZ")) { prompt(.gzip, items) }
                if items.count == 1, let item = items.first, FileArchive.supports(item.name) {
                    Button(tr("Extract into folder")) { prompt(.extract, items) }
                }
            }.disabled(cannotWrite || browser.busy || items.contains(where: \.link))
            let other = pane.tabs.filter { $0 !== tab && $0.ready && $0.path != tab.path }
            if !other.isEmpty {
                ForEach([false, true], id: \.self) { move in
                    Menu(move ? tr("Move to tab") : tr("Copy to tab")) {
                        ForEach(other) { destination in
                            Button(destination.path) {
                                browser.send(items, into: destination.path, move: move, remote: remote, connection: connection, access: model.access)
                            }
                        }
                    }.disabled(cannotWrite || browser.busy)
                }
            }
            Button(tr("Delete"), role: .destructive) { prompt(.remove, items) }.disabled(cannotWrite || browser.busy)
        }
    }

    private func preview(_ item: FileEntry) {
        let files = browser
        files.togglePreview(item, session: session) {
            !model.access.locked && model.page == .files && model.files === files
        }
    }

    private func external(_ item: FileEntry, application: URL) {
        let files = browser
        files.openExternal(item, application: application, session: session, access: model.access) {
            model.files === files
        }
    }

    private func open(_ item: FileEntry) {
        browser.open(item, in: tab, session: session)
    }

    private func prompt(_ operation: FileOperation, _ items: [FileEntry] = []) {
        guard !cannotWrite else { return }
        action = operation
        targets = items
        input = (items.first?.name ?? "") + (operation == .symlink ? ".link" : "")
        if let archive = operation.archive { input = archive.suggested(items) }
        if operation == .remove { removing = true } else { editing = true }
    }

    private func openCreatedFile() {
        defer { created = nil }
        guard let created, model.session === connection, !model.access.locked, browser.editor == nil else { return }
        browser.editor = DocumentDraft(created)
    }

}

private struct FileNameEditor: View {
    let operation: FileOperation
    let items: [FileEntry]
    let folder: String
    let session: SSHSession?
    let original: String
    @State var name: String
    let saved: (OpenDocument?) -> Void
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var submitted = false
    @FocusState private var focused: Bool

    var body: some View {
        let browser = model.files
        let context = (session?.server.name ?? tr("This Mac")) + " · " + (items.first?.path ?? folder)
        EditorSheet(title: operation.title, symbol: operation == .folder ? "folder.badge.plus" : "doc",
                    context: context, width: LayoutMetrics.promptWidth, height: 282, dirty: name != original,
                    message: submitted ? browser.notice : nil) {
            Field(label: tr("Name")) {
                TextField(tr("Name"), text: $name).formField().focused($focused)
            }
            if items.count > 1 {
                Text(items.dropFirst().prefix(4).map(\.path).joined(separator: "\n") + (items.count > 5 ? "\n…" : ""))
                    .font(.detailText).foregroundStyle(Palette.muted)
            }
        } actions: {
            if browser.busy { ProgressView().controlSize(.small) }
            Button(tr("Save")) {
                guard !model.access.locked, session == nil || model.session === session else { return }
                submitted = true
                browser.perform(operation, items: items, name: name, folder: folder, session: session, access: model.access) { document in
                    saved(document)
                    dismiss()
                }
            }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(name.isEmpty)
        }
        .disabled(browser.busy).interactiveDismissDisabled(browser.busy || name != original)
        .onAppear { focused = true }
    }
}

struct FileLocationBar: View {
    @Bindable var tab: FolderTab
    let remote: Bool
    @FocusState private var typingPath: Bool

    var body: some View {
        HStack(spacing: 2) {
            IconButton("chevron.left", tr("Back")) {
                if let path = tab.history.last { tab.navigate(path, back: true) }
            }.disabled(tab.history.isEmpty)
            IconButton("arrow.up", tr("Parent folder")) { tab.navigate(FilePath.parent(tab.path)) }
                .disabled(!tab.path.hasPrefix("/") || tab.path == "/")
            IconButton("house", tr("Home")) { tab.navigate(remote ? "." : NSHomeDirectory()) }
            TextField(tr("Path"), text: $tab.field)
                .focused($typingPath).foregroundStyle(typingPath ? Palette.text : .clear)
                .overlay(alignment: .leading) {
                    if !typingPath {
                        Text(verbatim: tab.path).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Palette.text).allowsHitTesting(false)
                    }
                }
                .formField().help(tab.path).onSubmit {
                typingPath = false
                var path = tab.field
                if remote && path == "~" { path = "." }
                else if remote && path.hasPrefix("~/") { path = String(path.dropFirst(2)) }
                else if !path.hasPrefix("/") && !path.hasPrefix("~") { path = FilePath.join(tab.path, path) }
                tab.navigate(path)
            }
            IconButton("arrow.clockwise", tr("Refresh")) { tab.request = UUID() }
        }
    }
}
