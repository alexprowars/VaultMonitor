import SwiftUI

struct SambaEditor: View {
    let connection: SSHSession
    let info: SambaInventory
    @State var draft: SambaDraft
    @Environment(\.dismiss) private var dismiss
    @Environment(Workspace.self) private var model
    @State var tab = 0
    @State private var browsing = false
    @State private var issue: String?
    @State private var pending: RemoteChange?
    private var title: String {
        draft.machine ? tr("Set up Time Machine") : draft.source == nil ? tr("New share") : tr("Edit share")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label(title, systemImage: draft.machine ? "clock.arrow.circlepath" : "folder.badge.person.crop").font(.dialogTitle)
                Spacer()
                Text(connection.server.name).foregroundStyle(Palette.muted)
            }
            if !draft.machine {
                PanelTabs(section: $tab, titles: [tr("Folder and access"), tr("File ownership"), tr("macOS and recycle bin")])
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.panel) {
                    if tab == 1 { ownership }
                    else if tab == 2 { options }
                    else {
                        location
                        if draft.machine { timeMachine }
                        else { permissions }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
            }.frame(height: draft.machine ? 320 : 348)
            if let issue { Notice(text: issue) }
            HStack {
                Text(tr("Validate with testparm and reload smbd")).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(draft.source == nil ? tr("Create") : tr("Save")) { prepare() }
                    .buttonStyle(ActionStyle(primary: true)).disabled(model.changing || draft.name.isEmpty || draft.path.isEmpty)
            }
        }
        .sheetBody(width: 638)
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
        .sheet(isPresented: $browsing) {
            RemoteFolderPicker(connection: connection, folder: FolderTab(start)) { path in
                draft.path = draft.machine ? FilePath.join(path, (draft.path as NSString).lastPathComponent) : path
                if draft.name.isEmpty { draft.name = (draft.path as NSString).lastPathComponent }
            }
        }
    }

    private var start: String {
        if draft.path.isEmpty { return model.files.remote.current.ready ? model.files.remote.current.path : "/" }
        return draft.machine ? FilePath.parent(draft.path) : draft.path
    }

    private var location: some View {
        HStack(alignment: .bottom, spacing: Spacing.control) {
            Field(label: tr("Share name")) {
                TextField("Media", text: $draft.name).formField().disabled(draft.source != nil)
            }.frame(width: 165)
            Field(label: draft.machine ? tr("New directory") : tr("Server directory")) {
                TextField("/srv/media", text: $draft.path).formField()
            }
            IconButton("folder", draft.machine ? tr("Choose parent directory") : tr("Choose directory")) {
                browsing = true
            }.barControl()
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: 18) {
                Picker(tr("Mode"), selection: $draft.readOnly) {
                    Text(tr("Read only")).tag(true)
                    Text(tr("Read and write")).tag(false)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Toggle(tr("Hidden"), isOn: $draft.hidden)
                Toggle(tr("Guest access"), isOn: $draft.guest)
            }
            Divider()
            HStack {
                Text(tr("Users and groups")).font(.headline)
                Spacer()
                Picker("valid users", selection: $draft.accessMode) {
                    Text(tr("Inherit from server")).tag(SambaDraft.AccessMode.inherit)
                    Text(tr("Custom list")).tag(SambaDraft.AccessMode.list)
                    Text(tr("Allow all users")).tag(SambaDraft.AccessMode.everyone)
                }.labelsHidden().frame(width: 240)
            }
            if draft.accessMode == .list {
                principalList("valid users", "valid users")
            } else {
                let inherited = draft.accessMode == .inherit ? info.setting("valid users") : ""
                HStack {
                    Text("valid users").frame(width: 125, alignment: .leading)
                    Text(inherited.isEmpty ? tr("Allow all users") : inherited)
                        .foregroundStyle(Palette.muted).textSelection(.enabled)
                }.frame(minHeight: 29)
            }
            principalList(tr("Denied"), "invalid users")
            principalList(tr("Read only"), "read list")
            principalList(tr("Read and write"), "write list")
            Text(draft.guest ? tr("Guest access also requires server guest mapping, an allowed guest account and filesystem permissions.") :
                    tr("Separate names with spaces. Use @group for a system group. Write overrides read, and a denial takes precedence."))
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }.toggleStyle(.checkbox)
    }

    private func principalList(_ title: String, _ key: String) -> some View {
        HStack {
            Text(title).frame(width: 125, alignment: .leading)
            TextField(key, text: Binding(get: { draft.lists[key] ?? "" }, set: { draft.lists[key] = $0 })).textFieldStyle(.plain)
                .padding(.horizontal, Spacing.control).frame(height: 29).panel(Palette.field, radius: 7)
            SMBPrincipalMenu(info: info) { name in
                var list = SambaShare.tokens(draft.lists[key] ?? "")
                if !list.contains(name) { list.append(name) }
                draft.lists[key] = list.joined(separator: " ")
            }
        }
    }

    private var ownership: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(tr("File operations on the server"), systemImage: "person.badge.key").font(.headline)
            Text(tr("Samba checks the login and share rules first. The selected system account then reads and writes files for all allowed clients."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 13) {
                identityPicker("force user", title: tr("Run as user"), selection: $draft.forceUser, options: info.system)
                identityPicker("force group", title: tr("Primary group"), selection: $draft.forceGroup, options: info.groups)
            }
            if let group = draft.forceGroup, !group.isEmpty {
                Toggle(tr("Use this group only for its members (+)"), isOn: Binding(
                    get: { group.hasPrefix("+") },
                    set: { enabled in
                        let name = group.hasPrefix("+") ? String(group.dropFirst()) : group
                        draft.forceGroup = (enabled ? "+" : "") + name
                    })).toggleStyle(.checkbox)
            }
            if guestUsesIdentity {
                Notice(text: tr("Guests can use the selected system account. Review the share permissions before saving."))
            }
            Text(tr("Existing files keep their owners. Reconnect SMB clients to use the new settings."))
                .font(.caption).foregroundStyle(Palette.muted)
        }
    }

    private var guestUsesIdentity: Bool {
        draft.guest && (!(draft.forceUser ?? info.setting("force user")).isEmpty ||
                        !(draft.forceGroup ?? info.setting("force group")).isEmpty)
    }

    private func identityPicker(_ key: String, title: String, selection: Binding<String?>, options: [String]) -> some View {
        let inherited = info.setting(key)
        let names = options.filter { $0 != "root" }
        return GridRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(key).font(.caption.monospaced()).foregroundStyle(Palette.muted)
            }
            Picker(title, selection: selection) {
                Text(tr("Inherit from server") + (inherited.isEmpty ? "" : " · " + inherited)).tag(String?.none)
                Text(tr("No override")).tag(Optional(""))
                Divider()
                if let current = selection.wrappedValue, !current.isEmpty, !names.contains(current) {
                    Text(current).tag(Optional(current))
                }
                ForEach(names, id: \.self) { name in Text(name).tag(Optional(name)) }
            }.labelsHidden().frame(maxWidth: 350)
        }
    }

    private var timeMachine: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Text(tr("Choose an existing parent directory. A new private folder will be created for the selected user (0700)."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Picker(tr("Samba user"), selection: $draft.user) {
                Text(tr("Select a user")).tag("")
                ForEach(info.active, id: \.self) { Text($0).tag($0) }
            }.frame(maxWidth: 350)
            if info.active.isEmpty { Notice(text: tr("Create or unlock a Samba account in Users first.")) }
            capacity
            Label(tr("vfs_fruit, Finder metadata and Time Machine will be enabled."), systemImage: "checkmark.circle")
            Label(info.mdns ? tr("Bonjour is available. Samba can advertise Time Machine destinations.")
                            : tr("Bonjour was not detected. Use the SMB address to connect in Finder."), systemImage: "bonjour")
                .foregroundStyle(info.mdns ? Palette.green : Palette.amber)
        }
    }

    private var capacity: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack {
                Text(tr("Reported capacity"))
                TextField("500G", text: $draft.limit).formField().frame(width: 110)
            }
            Text(tr("For example, 500G or 2T. This is the size shown to macOS. A filesystem quota is separate."))
                .font(.caption).foregroundStyle(Palette.muted)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 13) {
            Toggle(tr("macOS compatibility (vfs_fruit)"), isOn: $draft.fruit).disabled(draft.source?.machine == true)
            Picker(tr("Finder metadata"), selection: $draft.metadata) {
                Text("Stream · streams_xattr").tag("stream")
                Text("Netatalk").tag("netatalk")
            }.frame(maxWidth: 380).disabled(!draft.fruit)
            Text(tr("Requires samba-vfs-modules. Changing the metadata format does not migrate existing Finder tags."))
                .font(.caption).foregroundStyle(Palette.muted)
            if draft.source?.machine == true { capacity }
            Divider()
            Toggle(tr("Keep deleted files and versions"), isOn: $draft.recycle)
            if draft.recycle {
                if let source = draft.source, source.recycle && !source.managedBin {
                    Notice(text: tr("This share has a custom recycle repository. Its contents and retention policy are managed on the server."))
                } else {
                    HStack {
                        Text(tr("Delete after"))
                        TextField("0", text: $draft.days).formField().frame(width: 76)
                        Text(tr("days (0 keeps files indefinitely)"))
                    }
                    Text(tr("Files are stored in .recycle/%U with their original folder tree. Automatic cleanup runs daily at 03:17 on the server using cron."))
                        .font(.caption).foregroundStyle(Palette.muted)
                }
            }
        }.toggleStyle(.checkbox)
    }

    private func prepare() {
        do {
            let request = try draft.request(info)
            var details = [draft.name + " · " + draft.path]
            if let user = request.user { details.append(tr("Samba user") + " · " + user) }
            var inheritedKeys = request.inherit ?? []
            if draft.source == nil && !draft.machine && draft.accessMode == .inherit { inheritedKeys.append("valid users") }
            for key in inheritedKeys {
                let inherited = info.setting(key)
                let value = inherited.isEmpty && key == "valid users" ? tr("Allow all users") : inherited
                details.append(key + " → " + tr("Inherit from server") + (value.isEmpty ? "" : " · " + value))
            }
            if guestUsesIdentity {
                details.append(tr("Guests can use the selected system account. Review the share permissions before saving."))
            }
            for (key,value) in (request.fields ?? [:]).sorted(by: { $0.key < $1.key }) where key != "path" {
                let empty = key == "valid users" ? tr("Allow all users") : "—"
                details.append(key + " = " + (value.isEmpty ? empty : value))
            }
            if let fruit = request.fruit { details.append("vfs_fruit " + (fruit ? "✓" : "−")) }
            if let bin = request.recycle { details.append(tr("Recycle bin") + (bin ? " ✓" : " −")) }
            if let days = request.days {
                details.append(days > 0 ? tr("Cron will permanently remove recycled files older than \(String(days)) days.") : tr("Automatic cleanup is off."))
            }
            var change = try request.change(title, details.joined(separator: "\n"), destructive: (request.days ?? 0) > 0)
            if draft.source == nil {
                let server = connection.server
                let custom = UserDefaults.standard.string(forKey: SMBAddress.hostKey(server)) ?? ""
                if let url = SMBAddress.url(host: custom.isEmpty ? server.host : custom, share: draft.name) {
                    change.finderURL = url
                    change.success = url.absoluteString + "\n\n" + (change.success ?? "")
                }
            }
            pending = change
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}
