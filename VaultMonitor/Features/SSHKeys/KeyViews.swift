import SwiftUI
import SwiftData

struct ImportKeyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var keys: [SSHKey]
    @State private var vm = KeyImportViewModel()
    var onImport: (SSHKey) -> Void = { _ in }

    var body: some View {
        @Bindable var vm = vm
        EditorSheet(title: tr("Import SSH Key"), symbol: "key", context: tr("This Mac"),
                    width: LayoutMetrics.promptWidth, height: 440,
                    dirty: !vm.name.isEmpty || !vm.phrase.isEmpty || vm.file != nil, message: vm.error) {
            Text(tr("Select an OpenSSH or PEM private key. A copy will be saved in this Mac’s Keychain. Your passphrase will not be saved."))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.muted)
            Button { Task { await choose() } } label: {
                Label(vm.file?.lastPathComponent ?? tr("Choose File…"), systemImage: "folder").frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle())
            Field(label: tr("Name")) { TextField(tr("Work key"), text: $vm.name).formField() }
            Field(label: tr("Passphrase")) {
                SecureField(tr("Leave blank for an unencrypted key"), text: $vm.phrase).formField()
            }
        } actions: {
            if vm.saving { ProgressView().controlSize(.small) }
            Button(tr("Import")) {
                Task {
                    if let key = await vm.save(keys: keys, in: context) { onImport(key); dismiss() }
                }
            }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary: true))
                .disabled(!vm.canSave)
        }.disabled(vm.saving).interactiveDismissDisabled(vm.saving)
        .onDisappear { vm.phrase = "" }
    }

    private func choose() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL.homeDirectory.appending(path: ".ssh")
        panel.prompt = tr("Choose")
        if await panel.begin() == .OK, let url = panel.url {
            vm.choose(url)
        }
    }
}

struct KeyLibrary: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SSHKey.name) private var keys: [SSHKey]
    @Query private var servers: [SavedServer]
    @State private var importing = false
    @State private var deletion: SSHKey?
    @State private var vm = KeyLibraryViewModel()

    static var grid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("SSH key"), weight: 20, minimum: 364),
            .init(tr("Servers"), weight: 80, minimum: 128)
        ], actionsWidth: LayoutMetrics.rowActionSize)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            PanelToolbar {
                Text(tr("SSH Keys")).font(.dialogTitle)
            } trailing: {
                CreateButton(tr("Import")) { importing = true }
            }
            if keys.isEmpty {
                EmptyMessage(icon: "key", title: tr("No imported keys"),
                             detail: tr("Automatic login with macOS SSH works without importing keys.")).frame(height: 190)
            } else {
                let grid = Self.grid
                RecordList(rows: keys, error: nil, loading: false, header: { grid.header }) { key in
                    let used = servers.filter { $0.keyID == key.id }.map(\.name).sorted()
                    let names = used.joined(separator: ", ")
                    grid.row {
                        HStack(spacing: Spacing.small) {
                            Glyph(name: key.encrypted ? "lock.fill" : "key")
                            VStack(alignment: .leading, spacing: Spacing.tight) {
                                Text(key.name).font(.rowTitle).help(key.name)
                                Text(key.fingerprint).font(.codeDetail)
                                    .textSelection(.enabled).foregroundStyle(Palette.muted).help(key.fingerprint)
                            }
                        }
                        Text(used.isEmpty ? "—" : names).help(used.isEmpty ? "" : tr("Used by profiles · ") + names)
                    } commands: {
                        IconButton("trash", used.isEmpty ? tr("Delete from Keychain") : tr("Change the sign-in method in these profiles"),
                                   subject: key.name) { deletion = key }
                            .disabled(!used.isEmpty)
                    }.recordInsets(.detail)
                }
                .frame(height: LayoutMetrics.tableHeaderHeight + CGFloat(min(keys.count, 6)) * LayoutMetrics.detailRowHeight)
            }
            if let error = vm.error { Notice(text: error) }
            HStack { Spacer(); Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.sheetBody(width: LayoutMetrics.editorWidth)
            .sheet(isPresented: $importing) { ImportKeyView() }
            .alert(tr("Delete “\(deletion?.name ?? "")” from Keychain?"), isPresented: .init(get: { deletion != nil },
                                                                                              set: { if !$0 { deletion = nil } })) {
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Delete"), role: .destructive) {
                    guard let deletion, keys.contains(where: { $0.id == deletion.id }),
                          !servers.contains(where: { $0.keyID == deletion.id }) else { return }
                    Task { await vm.delete(deletion, from: context) }
                }
            } message: { Text(tr("The original file will remain on disk.")) }
    }
}

struct UnlockKeyView: View {
    let server: Server
    @Environment(Workspace.self) private var model
    @State private var phrase = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(tr("Unlock Key"), systemImage: "lock").font(.dialogTitle)
            Text(tr("Enter the SSH key passphrase to connect to \(server.address)."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            SecureField(tr("Passphrase"), text: $phrase).formField()
            HStack {
                Button(tr("Cancel")) { model.connector.answerPassphrase(nil) }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Spacer()
                Button(tr("Connect")) {
                    model.connector.answerPassphrase(phrase)
                    phrase = ""
                }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary: true)).disabled(phrase.isEmpty)
            }
        }.sheetBody(width: 410).interactiveDismissDisabled()
    }
}
