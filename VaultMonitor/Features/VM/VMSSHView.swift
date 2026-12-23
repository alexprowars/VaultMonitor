import SwiftData
import SwiftUI

struct VMSSHButton: View {
    let guest: VMGuest
    var showTitle = false
    var compactLabel = false
    @Environment(Workspace.self) private var model

    var body: some View {
        let ssh = model.guestSSH
        let busy = ssh.connecting == guest.id
        let title = busy ? tr("Cancel") : tr("Connect via SSH")
        let hint = busy || guest.running ? title : tr("Start the VM before connecting over SSH.")
        let connect = {
            if busy { ssh.cancel() } else { ssh.connect(guest, in: model) }
        }
        Group {
            if showTitle {
                Button(title, action: connect).buttonStyle(ActionStyle()).fixedSize()
            } else if compactLabel && !busy {
                Button("SSH", action: connect).buttonStyle(ActionStyle()).fixedSize()
                    .accessibilityLabel(title + " · " + guest.name)
            } else {
                IconButton(busy ? "xmark.circle" : "terminal", title, subject: guest.name, action: connect)
            }
        }
        .disabled(!busy && (!guest.running || ssh.connecting != nil))
        .help(hint + " · " + guest.name)
        .contextMenu {
            Button(tr("Guest SSH settings")) { ssh.edit(guest, in: model) }
                .disabled(ssh.connecting != nil)
        }
    }
}

struct VMSSHRow: View {
    let guest: VMGuest
    let connection: SSHSession
    @Environment(Workspace.self) private var model

    var body: some View {
        let ssh = model.guestSSH
        let saved = ssh.profile(for: guest, host: connection.profile.id)
        HStack {
            Glyph(name: "terminal")
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("Guest SSH")).font(.groupHeading)
                if ssh.connecting == guest.id {
                    Text(tr("Connecting…")).foregroundStyle(Palette.muted)
                } else if saved.user.isEmpty {
                    Text(tr("Set the guest account once for one-click access."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text([saved.user, saved.address.isEmpty ? tr("Automatic IP") : saved.address, String(saved.port)]
                        .joined(separator: " · ")).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            IconButton("slider.horizontal.3", tr("Guest SSH settings")) {
                ssh.edit(guest, in: model)
            }.disabled(ssh.connecting != nil)
            VMSSHButton(guest: guest, showTitle: true)
        }
    }
}

struct VMSSHSettingsView: View {
    let editor: VMSSHController.Editor
    let connection: SSHSession
    @State var addresses = Feed<[String]>()
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let guest = model.page == .vm ? model.sections.vm.feed.value?.machines.first { $0.id == editor.guest.id } : nil
        let target = guest ?? editor.guest
        VMSSHForm(editor: editor, connection: connection, guest: target, addresses: addresses) { profile, phrase, connect in
            guard model.session === connection, !model.access.locked else { return }
            try model.guestSSH.save(profile, for: target, host: editor.host)
            dismiss()
            if connect { model.guestSSH.connect(target, in: model, tab: editor.tab, phrase: phrase) }
        }
    }
}

struct VMSSHForm: View {
    let editor: VMSSHController.Editor
    let connection: SSHSession
    let guest: VMGuest
    let sftp: Bool
    let save: (VMSSHProfile, String?, Bool) throws -> Void
    @Query(sort: \SSHKey.name) private var keys: [SSHKey]
    @State private var draft: VMSSHProfile
    @State private var port: String
    @State private var phrase = ""
    @State private var importing = false
    @State private var error: String?
    @State private var refresh = UUID()
    @State private var addresses: Feed<[String]>
    @FocusState private var focus: Focus?
    private enum Focus { case user, address, phrase }

    init(editor: VMSSHController.Editor, connection: SSHSession, guest: VMGuest,
         addresses: Feed<[String]> = Feed(), sftp: Bool = false,
         save: @escaping (VMSSHProfile, String?, Bool) throws -> Void) {
        self.editor = editor
        self.connection = connection
        self.guest = guest
        self.sftp = sftp
        self.save = save
        _draft = State(initialValue: editor.profile)
        _port = State(initialValue: String(editor.profile.port))
        _error = State(initialValue: editor.message)
        _addresses = State(initialValue: addresses)
    }

    private var selectedKey: SSHKey? { keys.first { $0.id == draft.keyID } }
    private var running: Bool { guest.running }
    private var needsPhrase: Bool { selectedKey?.encrypted == true }
    private var missingKey: Bool { draft.keyID != nil && selectedKey == nil }

    var body: some View {
        EditorSheet(title: sftp ? tr("Transfer files via SFTP") : tr("Guest SSH settings"), symbol: sftp ? "folder" : "terminal",
                    context: connection.server.name + " → " + editor.guest.name, width: 530, height: needsPhrase && running ? 540 : 495,
                    dirty: draft != editor.profile || port != String(editor.profile.port) || !phrase.isEmpty) {
            HStack(spacing: Spacing.row) {
                Field(label: tr("Guest account")) {
                    TextField("debian", text: $draft.user).formField().focused($focus, equals: .user)
                }
                Field(label: tr("Port")) {
                    TextField("22", text: $port).formField()
                }.frame(width: 94)
            }
            addressField
            Field(label: tr("Authentication")) {
                HStack(spacing: Spacing.control) {
                    Picker(tr("Key"), selection: $draft.keyID) {
                        Text(tr("Mac SSH keys or guest password")).tag(nil as UUID?)
                        if missingKey { Text(tr("Key unavailable")).tag(draft.keyID) }
                        if !keys.isEmpty { Divider() }
                        ForEach(keys) { key in Text(key.name).tag(Optional(key.id)) }
                    }.formPicker().accessibilityLabel(tr("Authentication"))
                        .onChange(of: draft.keyID) { phrase = "" }
                    Button(tr("Import…")) { importing = true }.buttonStyle(ActionStyle()).fieldControl()
                }
            }
            if needsPhrase && running {
                Field(label: tr("Key passphrase")) {
                    SecureField(tr("Key passphrase"), text: $phrase).formField().focused($focus, equals: .phrase)
                }
            }
            if let error {
                Notice(text: error)
            } else {
                Text(sftp ? tr("Use the SSH account inside the VM. SFTP must be enabled there. Passwords and passphrases are never saved.") :
                     tr("SSH runs on your Mac through the connected host. Verify the guest fingerprint in the terminal on first use. Passwords and passphrases are never saved."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if !sftp {
                Button(tr("Save")) { submit(connect: false) }.buttonStyle(ActionStyle()).disabled(missingKey)
            }
            if running {
                Button(tr("Save and Connect")) { submit(connect: true) }
                    .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(missingKey || (needsPhrase && phrase.isEmpty))
            }
        }
        .onAppear { focus = draft.user.isEmpty ? .user : needsPhrase ? .phrase : .address }
        .onDisappear { phrase = "" }
        .sheet(isPresented: $importing) { ImportKeyView { key in draft.keyID = key.id } }
        .task(id: refresh.uuidString + guest.stamp) {
            addresses.reset()
            guard running else { return }
            await addresses.poll { try await VMSSHLookup(guest, detect: true).resolve(on: connection) }
        }
    }

    private var addressField: some View {
        Field(label: tr("Guest IP address")) {
            HStack(spacing: Spacing.control) {
                TextField(text: $draft.address, prompt: Text(tr("Automatic IP") + (addresses.value?.first.map { " · " + $0 } ?? ""))) {
                    Text(tr("Guest IP address"))
                }.formField().focused($focus, equals: .address)
                Menu {
                    Button(tr("Automatic IP")) { draft.address = "" }
                    ForEach(addresses.value ?? [], id: \.self) { ip in
                        Button(ip) { draft.address = ip }
                    }
                } label: { Image(systemName: "list.bullet") }
                .fixedSize().help(tr("Detected IP addresses"))
                if running {
                    if addresses.loading { ProgressView().controlSize(.small).frame(width: LayoutMetrics.iconButtonSize) }
                    else { IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() } }
                }
            }
            if running && draft.address.isEmpty && error == nil && (addresses.error != nil || addresses.value?.isEmpty == true) {
                Text(addresses.error ?? tr("No guest IP found. Enter it manually or check DHCP and QEMU Guest Agent."))
                    .foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(tr("Leave empty to detect the current IP at each connection.")).font(.detailText).foregroundStyle(Palette.muted)
            }
        }
    }

    private func submit(connect: Bool) {
        guard connection.profile.id == editor.host, !missingKey else { return }
        do {
            var profile = draft
            profile.port = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            profile.user = profile.user.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.address = profile.address.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.encrypted = needsPhrase
            try save(profile, needsPhrase ? phrase : nil, connect)
            phrase = ""
        } catch { self.error = error.localizedDescription }
    }
}
