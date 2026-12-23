import SwiftUI

struct VNCFilesSheet: View {
    let files: VNCFiles
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            if let browser = files.browser, let session = files.session {
                connected(browser, session)
            } else if let editor = files.editor {
                VMSSHForm(editor: editor, connection: files.host, guest: files.guest, sftp: true) { profile, phrase, _ in
                    try files.save(profile, phrase: phrase)
                }.id(editor.id)
            } else if let question = files.prompt {
                VNCFileLogin(files: files, question: question).id(question)
            } else {
                VStack(alignment: .leading, spacing: Spacing.section) {
                    heading
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(tr("Connecting…"))
                        Spacer()
                        Button(tr("Cancel")) { files.hide(); dismiss() }
                            .buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    }
                }.sheetBody(width: 460)
            }
        }.fixedSize().presentationSizing(.fitted)
    }

    private var heading: some View {
        HStack(spacing: Spacing.row) {
            Glyph(name: "folder")
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("Transfer files via SFTP")).font(.dialogTitle)
                Text(files.endpoint.isEmpty ? files.guest.name : files.guest.name + " · " + files.endpoint)
                    .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private func connected(_ browser: FileBrowser, _ session: SSHSession) -> some View {
        VStack(spacing: Spacing.row) {
            HStack(spacing: Spacing.control) {
                heading
                Spacer()
                IconButton("slider.horizontal.3", tr("Guest SSH settings")) { files.edit() }
                    .disabled(files.pending != 0 || browser.busy)
                Button(tr("Disconnect SFTP")) { files.disconnect(); dismiss() }
                    .buttonStyle(ActionStyle()).disabled(files.pending != 0 || browser.busy)
            }
            HStack(spacing: Spacing.control) {
                VNCFilePane(browser: browser, connection: session, remote: false)
                VNCFilePane(browser: browser, connection: session, remote: true)
            }.frame(height: 358)
            if let notice = browser.notice {
                HStack {
                    Text(notice).lineLimit(2).foregroundStyle(Palette.red).textSelection(.enabled)
                    Spacer()
                    IconButton("xmark", tr("Close")) { browser.notice = nil }
                }
            }
            if !browser.transfers.jobs.isEmpty { TransferBar(queue: browser.transfers) }
            HStack(spacing: Spacing.panel) {
                Text(files.pending > 0 ? tr("Transfers continue while this panel is hidden. Keep VNC open.") :
                        tr("Drag files and folders between panels or use Finder. Existing files are kept."))
                    .foregroundStyle(Palette.muted).font(.detailText).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(tr("Hide")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
        }.sheetBody(width: 868)
    }
}

private struct VNCFileLogin: View {
    let files: VNCFiles
    let question: VMFilePrompt
    @Environment(\.dismiss) private var dismiss
    @State private var secret = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "lock.shield")
                VStack(alignment: .leading, spacing: 3) {
                    Text("SFTP · " + files.guest.name).font(.dialogTitle).lineLimit(1)
                    Text(files.endpoint).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            switch question {
            case .trust(let fingerprint):
                Text(tr("Verify the guest SSH fingerprint before trusting this VM."))
                    .fixedSize(horizontal: false, vertical: true)
                Text(fingerprint).font(.codeDetail).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(Spacing.row).frame(maxWidth: .infinity, alignment: .leading).panel()
            case .password:
                secretField(tr("Guest account password"))
            case .passphrase(let key):
                Text(key).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted)
                secretField(tr("Key passphrase"))
            }
            Divider()
            HStack {
                Button(tr("Cancel")) {
                    secret = ""
                    files.hide()
                    dismiss()
                }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                if case .trust = question {
                    Button(tr("Trust and connect")) { files.respond("yes") }.buttonStyle(ActionStyle(primary: true))
                } else {
                    Button(tr("Connect")) { files.respond(secret); secret = "" }
                        .buttonStyle(ActionStyle(primary: true)).disabled(secret.isEmpty).keyboardShortcut(.defaultAction)
                }
            }
        }.sheetBody(width: 510).onAppear { focused = true }.onDisappear { secret = "" }
    }

    private func secretField(_ label: String) -> some View {
        Field(label: label) { SecureField(label, text: $secret).formField().focused($focused) }
    }
}

private struct VNCFilePane: View {
    let browser: FileBrowser
    let connection: SSHSession
    let remote: Bool
    @State private var folderName = ""
    @State private var creating = false

    private var tab: FolderTab { (remote ? browser.remote : browser.local).current }
    private var destination: FolderTab { (remote ? browser.local : browser.remote).current }
    private var session: SSHSession? { remote ? connection : nil }
    private var direction: String { remote ? tr("Download to Mac") : tr("Upload to VM") }

    var body: some View {
        @Bindable var tab = tab
        let rows = tab.rows
        let selected = rows.filter { tab.selection.contains($0.id) }
        VStack(spacing: Spacing.compact) {
            HStack(spacing: Spacing.small) {
                Label(remote ? connection.server.name : tr("This Mac"),
                      systemImage: remote ? "desktopcomputer" : "laptopcomputer")
                    .font(.groupHeading).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if tab.loading { ProgressView().controlSize(.mini) }
                Button { copy(selected) } label: {
                    Label(direction, systemImage: remote ? "arrow.left" : "arrow.right")
                }.buttonStyle(ActionStyle(primary: true)).fixedSize().disabled(!canCopy(selected))
            }
            FileLocationBar(tab: tab, remote: remote)
            HStack(spacing: Spacing.tight) {
                SearchBox(query: $tab.query, hint: tr("Search"))
                IconButton("folder.badge.plus", tr("New folder")) { folderName = ""; creating = true }
                    .disabled(!tab.ready || browser.busy)
                IconButton(tab.hidden ? "eye.slash" : "eye", tr("Hidden files")) { tab.hidden.toggle() }
                    .foregroundStyle(tab.hidden ? Palette.accent : Palette.muted)
            }
            if let error = tab.error {
                PanelMessage(message: error, failed: true).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FileTable(rows: rows, selection: $tab.selection, remote: remote, folder: tab.ready ? tab.path : nil,
                          connection: connection, queue: browser.transfers, open: open) { items in
                    NSHostingMenu(rootView: commands(items))
                }
                .overlay {
                    if rows.isEmpty && !tab.loading { Text(tr("No entries")).foregroundStyle(Palette.muted).allowsHitTesting(false) }
                }
            }
            HStack {
                Text("\(selected.count) / \(rows.count)").monospacedDigit()
                Spacer()
                if selected.count == 1, let item = selected.first {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                }
            }.font(.detailText).foregroundStyle(Palette.muted)
        }
        .padding(Spacing.control).frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        .task(id: tab.request) { await tab.load(session) }
        .alert(tr("New folder"), isPresented: $creating) {
            TextField(tr("Name"), text: $folderName)
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Create")) {
                browser.perform(.folder, items: [], name: folderName, folder: tab.path, session: session)
            }.disabled(folderName.isEmpty)
        } message: { Text(tab.path) }
    }

    private func canCopy(_ items: [FileEntry]) -> Bool {
        !items.isEmpty && tab.ready && destination.ready && !browser.busy && connection.connected &&
        items.allSatisfy { $0.file || $0.directory }
    }

    private func copy(_ items: [FileEntry]) {
        guard canCopy(items) else { return }
        browser.copy(items, upload: !remote, session: connection)
    }

    private func open(_ item: FileEntry) {
        if item.directory { tab.navigate(item.path) }
        else if item.file { copy([item]) }
        else { browser.notice = tr("Cannot transfer a link or special file.") }
    }

    @ViewBuilder private func commands(_ items: [FileEntry]) -> some View {
        if items.count == 1, let folder = items.first, folder.directory {
            Button(tr("Open")) { tab.navigate(folder.path) }
        }
        Button(direction) { copy(items) }.disabled(!canCopy(items))
    }
}
