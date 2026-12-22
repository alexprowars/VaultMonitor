import SwiftUI

struct VMShareEditor: View {
    let connection: SSHSession
    @State var draft: VMShareDraft
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var browsing: VMMount?
    @State private var pending: RemoteChange?
    @State private var checking = false
    @State private var error: String?

    private var allowed: Bool {
        model.session === connection && !model.access.locked && !model.changing && !model.sections.vm.diskBusy
    }

    private var problem: String? {
        let request = draft.request
        guard let location = draft.location else { return tr("Choose a mounted filesystem.") }
        guard location.shareDirectory(request.path) else {
            return location.id == "/" ? tr("Choose a subfolder of /srv on the system disk.") :
                tr("Choose a subfolder on the selected filesystem.")
        }
        guard VMShare.validTag(request.tag) else {
            return tr("Use 1–36 Latin letters, digits, dots, underscores or hyphens. Start with a letter or digit.")
        }
        if draft.guest.shares?.contains(where: { $0.id != request.ref && $0.tag == request.tag }) == true {
            return tr("Use a unique tag and a folder that does not overlap another shared folder on this VM.")
        }
        if !draft.support.supports(request.method, readonly: request.readonly) {
            if request.method == "virtiofs" && draft.support.virtiofs {
                return tr("Read-only VirtioFS requires libvirt 11 and virtiofsd 1.13 or later. Try 9p.")
            }
            return tr("The host does not support this sharing method.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "folder.badge.person.crop")
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.request.ref.isEmpty ? tr("Share folder") : tr("Edit shared folder")).font(.dialogTitle)
                    Text(connection.server.name + " · " + draft.guest.name).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
            }
            Divider()
            VStack(alignment: .leading, spacing: Spacing.row) {
                hostFolder
                HStack(alignment: .bottom, spacing: Spacing.row) {
                    Field(label: tr("Mount tag")) {
                        TextField("shared", text: $draft.request.tag).formField()
                    }
                    Field(label: tr("Mount point in Linux")) {
                        Text("/mnt/" + draft.request.tag).font(.codeText).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, minHeight: LayoutMetrics.fieldHeight, alignment: .leading)
                    }.frame(width: 260)
                }
                HStack(spacing: Spacing.row) {
                    Picker(tr("Sharing method"), selection: $draft.request.method) {
                        Text("VirtioFS").tag("virtiofs").disabled(!draft.support.virtiofs)
                        Text("9p").tag("9p").disabled(!draft.support.nineP)
                    }.pickerStyle(.menu).controlSize(.large).fixedSize()
                    Spacer()
                    Toggle(tr("Read only"), isOn: $draft.request.readonly).toggleStyle(.checkbox)
                }
                Text(draft.request.method == "virtiofs" ?
                     tr("VirtioFS uses shared memory. Access depends on file permissions and user IDs on the host.") :
                     tr("9p requires a Linux guest with the 9p driver and host folder access for the QEMU account."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if !draft.request.readonly {
                    Notice(text: tr("The guest can change and delete files on the host. Share only with a trusted VM."))
                }
            }.disabled(checking)
            if let error { Notice(text: error) }
            else if let problem {
                Text(problem).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Save")) { check() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || checking || !allowed)
            }
        }
        .sheetBody(width: 560)
        .onChange(of: draft.request) { error = nil }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
        .sheet(item: $browsing) { location in
            RemoteFolderPicker(connection: connection, folder: FolderTab(location.shareRoot), root: location.shareRoot,
                               canChoose: { location.shareDirectory($0) },
                               canCreateIn: { $0 == location.shareRoot || location.shareDirectory($0) },
                               createFolder: { path in
                guard allowed, location.shareDirectory(path) else { throw Failure(tr("Invalid operation.")) }
                var request = draft.request
                request.op = .shareFolder
                request.path = path
                guard try await request.send(connection)["path"] == path else {
                    throw Failure(tr("The VM or one of its resources changed. Refresh and retry."))
                }
            }) { path in draft.request.path = path }
        }
    }

    private var hostFolder: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Picker(tr("Filesystem"), selection: Binding(get: { draft.request.mount }, set: { id in
                if let location = draft.mounts.first(where: { $0.id == id }) { draft.select(location) }
            })) {
                if draft.location == nil { Text(tr("Choose a mounted filesystem.")).tag("") }
                ForEach(draft.mounts) { location in
                    Text(location.id + " · " + Format.bytes(location.available) + " " + tr("available")).tag(location.id)
                }
            }.controlSize(.large)
            HStack(alignment: .bottom, spacing: Spacing.control) {
                Field(label: tr("Server directory")) {
                    TextField(tr("Server directory"), text: $draft.request.path).formField()
                }
                IconButton("folder", tr("Choose directory")) { browsing = draft.location }
                    .barControl().frame(height: LayoutMetrics.fieldHeight).disabled(draft.location == nil)
            }
        }
    }

    private func check() {
        guard allowed, !checking, problem == nil else { return }
        checking = true
        error = nil
        Task {
            defer { checking = false }
            do {
                var request = draft.request
                let result = try await request.send(connection)
                guard allowed, let token = result["token"], !token.isEmpty else {
                    throw Failure(tr("The VM or one of its resources changed. Refresh and retry."))
                }
                request.op = .saveShare
                request.token = token
                pending = try request.change(for: draft.guest)
            } catch { self.error = error.localizedDescription }
        }
    }
}
